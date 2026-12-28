import AVFoundation
import Photos
import PhotosUI
import SwiftUI
import UIKit

/// State grid: 6 sel foto, sel aktif, mode foto ulang, dan label.
@MainActor
final class GridViewModel: ObservableObject {
    @Published var photos: [GridPhoto?] = Array(repeating: nil, count: 6)
    @Published var activeIndex = 0
    @Published var retakeIndex: Int?
    @Published var label = ""

    var filledCount: Int {
        photos.compactMap { $0 }.count
    }

    var isFull: Bool {
        filledCount == photos.count
    }

    func selectEmptyCell(_ index: Int) {
        activeIndex = index
        if retakeIndex != index {
            retakeIndex = nil
        }
    }

    /// Foto ulang: sel jadi aktif, foto lama tetap tampil sampai
    /// jepretan/pilihan galeri berikutnya menimpanya.
    func beginRetake(_ index: Int) {
        activeIndex = index
        retakeIndex = index
    }

    func fill(_ image: UIImage, at index: Int) {
        photos[index] = GridPhoto(image: image)
        if retakeIndex == index {
            retakeIndex = nil
        }
        advance(from: index)
    }

    /// Isi banyak foto berurutan mulai dari sel awal, wrap-around,
    /// menimpa isi lama. Urutan array = urutan pilihan user.
    func fillMultiple(_ images: [UIImage], startingAt start: Int) {
        guard !images.isEmpty else { return }
        var lastIndex = start
        for (offset, image) in images.enumerated() {
            let index = (start + offset) % photos.count
            photos[index] = GridPhoto(image: image)
            if retakeIndex == index {
                retakeIndex = nil
            }
            lastIndex = index
        }
        advance(from: lastIndex)
    }

    func updateTransform(at index: Int, scale: CGFloat, offsetX: CGFloat, offsetY: CGFloat) {
        guard photos[index] != nil else { return }
        photos[index]?.scale = scale
        photos[index]?.offsetX = offsetX
        photos[index]?.offsetY = offsetY
    }

    func deletePhoto(at index: Int) {
        photos[index] = nil
        if retakeIndex == index {
            retakeIndex = nil
        }
        activeIndex = index
    }

    func reset() {
        photos = Array(repeating: nil, count: 6)
        activeIndex = 0
        retakeIndex = nil
        label = ""
    }

    private func advance(from index: Int) {
        for offset in 1...photos.count {
            let candidate = (index + offset) % photos.count
            if photos[candidate] == nil {
                activeIndex = candidate
                return
            }
        }
        activeIndex = index
    }
}

struct EditorTarget: Identifiable {
    let id: Int
}

struct ResultItem: Identifiable {
    let id = UUID()
    let image: UIImage
    let fileURL: URL?
}

struct ContentView: View {
    @StateObject private var camera = CameraManager()
    @StateObject private var model = GridViewModel()
    @Environment(\.scenePhase) private var scenePhase

    @State private var dialogIndex: Int?
    @State private var showPicker = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var pickerTargetIndex = 0
    @State private var showMultiPicker = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var multiPickerStartIndex = 0
    @State private var editorTarget: EditorTarget?
    @State private var showLabelSheet = false
    @State private var showResetConfirm = false
    @State private var resultItem: ResultItem?
    @State private var errorMessage: String?

    private var canShoot: Bool {
        camera.state == .running
            && !camera.isCapturing
            && (model.photos[model.activeIndex] == nil || model.retakeIndex == model.activeIndex)
    }

    var body: some View {
        GeometryReader { geo in
            // .ignoresSafeArea() di bawah membuat geo.safeAreaInsets
            // jadi 0, jadi inset asli dibaca dari window. Tanpa ini
            // bar atas ketutup Dynamic Island/status bar.
            let windowInsets = UIApplication.shared.connectedScenes
                .compactMap { ($0 as? UIWindowScene)?.keyWindow }
                .first?.safeAreaInsets ?? .zero
            let topInset = max(geo.safeAreaInsets.top, windowInsets.top)
            let bottomInset = max(geo.safeAreaInsets.bottom, windowInsets.bottom)
            let topBarHeight: CGFloat = 54
            let hintHeight: CGFloat = 24
            let bottomBarHeight: CGFloat = 104
            let availableHeight = geo.size.height
                - topInset - bottomInset
                - topBarHeight - hintHeight - bottomBarHeight
            let gridWidth = max(min(geo.size.width, availableHeight * 0.8), 0)
            let gridHeight = gridWidth * 1.25
            let gridRect = CGRect(
                x: (geo.size.width - gridWidth) / 2,
                y: topInset + topBarHeight,
                width: gridWidth,
                height: gridHeight
            )

            ZStack(alignment: .topLeading) {
                Color.black

                CameraPreviewView(session: camera.session)
                    .frame(width: geo.size.width, height: geo.size.height)

                // Gelapkan area di luar grid supaya framing sel jelas.
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: geo.size))
                    path.addRect(gridRect)
                }
                .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)

                VStack(spacing: 0) {
                    topBar
                        .frame(height: topBarHeight)

                    gridView(width: gridWidth, height: gridHeight)

                    Spacer(minLength: 0)

                    Text(hintText)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(height: hintHeight)

                    bottomBar
                        .frame(height: bottomBarHeight)
                }
                .frame(
                    width: geo.size.width,
                    height: geo.size.height - topInset - bottomInset
                )
                .padding(.top, topInset)

                if camera.state == .denied || camera.state == .unavailable {
                    if model.filledCount == 0 {
                        cameraUnavailableMessage
                            .frame(width: gridWidth, height: gridHeight)
                            .offset(x: gridRect.minX, y: gridRect.minY)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .onAppear {
            camera.start()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                camera.start()
            }
        }
        .confirmationDialog(
            "Sel \(dialogIndex.map { $0 + 1 } ?? 0)",
            isPresented: Binding(
                get: { dialogIndex != nil },
                set: { if !$0 { dialogIndex = nil } }
            ),
            titleVisibility: .visible,
            presenting: dialogIndex
        ) { index in
            Button("Atur Foto") {
                // Tunggu dialog tertutup dulu sebelum sheet tampil.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    editorTarget = EditorTarget(id: index)
                }
            }
            Button("Foto Ulang") {
                model.beginRetake(index)
            }
            Button("Ambil dari Galeri") {
                pickerTargetIndex = index
                // Tunggu dialog tertutup dulu sebelum picker tampil.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    showPicker = true
                }
            }
            Button("Hapus Foto", role: .destructive) {
                model.deletePhoto(at: index)
            }
            Button("Batal", role: .cancel) {}
        }
        .photosPicker(
            isPresented: $showPicker,
            selection: $pickerItem,
            matching: .images,
            photoLibrary: .shared()
        )
        .onChange(of: pickerItem) { _, newItem in
            guard let newItem else { return }
            loadPickedPhoto(newItem, into: pickerTargetIndex)
        }
        .photosPicker(
            isPresented: $showMultiPicker,
            selection: $pickerItems,
            maxSelectionCount: 6,
            matching: .images,
            photoLibrary: .shared()
        )
        .onChange(of: pickerItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            loadPickedPhotos(newItems, startingAt: multiPickerStartIndex)
        }
        .sheet(item: $editorTarget) { target in
            if let photo = model.photos[target.id] {
                PhotoEditorView(photo: photo, cellIndex: target.id) { scale, offsetX, offsetY in
                    model.updateTransform(
                        at: target.id,
                        scale: scale,
                        offsetX: offsetX,
                        offsetY: offsetY
                    )
                }
            }
        }
        .sheet(isPresented: $showLabelSheet) {
            LabelSheetView(initialLabel: model.label) { newLabel in
                model.label = newLabel
            }
        }
        .sheet(item: $resultItem) { item in
            ResultSheetView(item: item)
        }
        .alert("Hapus Semua?", isPresented: $showResetConfirm) {
            Button("Hapus Semua", role: .destructive) {
                model.reset()
            }
            Button("Batal", role: .cancel) {}
        } message: {
            Text("Semua foto dan keterangan akan dihapus.")
        }
        .alert(
            "GridCam",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var hintText: String {
        if camera.state == .denied {
            return "Izin kamera ditolak — pakai tombol galeri"
        }
        if camera.state == .unavailable {
            return "Kamera tidak tersedia — pakai tombol galeri"
        }
        if model.isFull, model.retakeIndex == nil {
            return "Semua sel terisi — tap Selesai"
        }
        if let retakeIndex = model.retakeIndex {
            return "Foto ulang sel \(retakeIndex + 1)"
        }
        return "Sel \(model.activeIndex + 1) dari 6 — tap sel lain buat kamera, ikon foto buat galeri"
    }

    private var cameraUnavailableMessage: some View {
        VStack(spacing: 12) {
            Image(systemName: "video.slash.fill")
                .font(.system(size: 40))
            Text(camera.state == .denied
                ? "Izin kamera ditolak.\nAktifkan izin Kamera untuk GridCam di Pengaturan, atau isi sel dari galeri."
                : "Kamera tidak tersedia di perangkat ini.\nIsi sel dari galeri.")
                .font(.callout)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.white)
        .padding(24)
        .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 16))
        .padding(20)
    }

    // MARK: - Bar atas

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                showResetConfirm = true
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .background(Color.white.opacity(0.15), in: Circle())
            }
            .disabled(model.filledCount == 0 && model.label.isEmpty)
            .opacity(model.filledCount == 0 && model.label.isEmpty ? 0.4 : 1)

            Button {
                camera.cycleFlashMode()
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: flashIconName)
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 40, height: 40)
                        .background(Color.white.opacity(0.15), in: Circle())
                    if camera.flashMode == .auto {
                        Text("A")
                            .font(.system(size: 10, weight: .bold))
                            .padding(2)
                            .background(Color.yellow, in: Circle())
                            .foregroundStyle(.black)
                    }
                }
            }
            .disabled(!camera.hasFlash)
            .opacity(camera.hasFlash ? 1 : 0.4)

            Spacer(minLength: 0)

            Button {
                showLabelSheet = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "tag.fill")
                    Text(model.label.isEmpty ? "Keterangan" : model.label)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(height: 40)
                .frame(maxWidth: 150)
                .background(Color.white.opacity(0.15), in: Capsule())
            }

            Button("Selesai") {
                finishTapped()
            }
            .font(.subheadline.weight(.bold))
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .disabled(model.filledCount == 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
    }

    private var flashIconName: String {
        switch camera.flashMode {
        case .on, .auto:
            return "bolt.fill"
        default:
            return "bolt.slash.fill"
        }
    }

    // MARK: - Grid

    private func gridView(width: CGFloat, height: CGFloat) -> some View {
        let cellWidth = width / 2
        let cellHeight = height / 3
        return ZStack(alignment: .top) {
            VStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<2, id: \.self) { column in
                            let index = row * 2 + column
                            GridCellView(
                                photo: model.photos[index],
                                index: index,
                                isActive: index == model.activeIndex,
                                isRetake: index == model.retakeIndex,
                                width: cellWidth,
                                height: cellHeight,
                                onTap: {
                                    cellTapped(index)
                                },
                                onGalleryTap: {
                                    // Impor galeri langsung ke sel ini,
                                    // tanpa mengubah urutan jepret.
                                    pickerTargetIndex = index
                                    showPicker = true
                                }
                            )
                        }
                    }
                }
            }

            if !model.label.isEmpty {
                bannerPreview(gridWidth: width)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: width, height: height)
        .clipped()
        .overlay(
            Rectangle()
                .stroke(Color.white.opacity(0.5), lineWidth: 1)
        )
    }

    private func bannerPreview(gridWidth: CGFloat) -> some View {
        let bannerWidth = min(max(CGFloat(model.label.count) * 13 + 80, 150), gridWidth * 0.78)
        return VStack(spacing: 0) {
            Rectangle()
                .fill(Color(red: 0.85, green: 0.05, blue: 0.15))
                .frame(width: gridWidth, height: 4)
            ZStack {
                TrapezoidShape(inset: 18)
                    .fill(Color(red: 10.0 / 255.0, green: 35.0 / 255.0, blue: 66.0 / 255.0))
                TrapezoidShape(inset: 18)
                    .stroke(Color(red: 0.85, green: 0.05, blue: 0.15), lineWidth: 2.5)
                Text(model.label)
                    .font(.system(size: 19, weight: .heavy))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 26)
            }
            .frame(width: bannerWidth, height: 38)
        }
    }

    // MARK: - Bar bawah

    private var bottomBar: some View {
        HStack {
            Button {
                // Galeri utama: tandai sampai 6 foto sekaligus,
                // diisi berurutan mulai dari sel aktif.
                multiPickerStartIndex = model.activeIndex
                showMultiPicker = true
            } label: {
                Image(systemName: "photo.on.rectangle")
                    .font(.system(size: 22, weight: .semibold))
                    .frame(width: 52, height: 52)
                    .background(Color.white.opacity(0.15), in: Circle())
            }
            .accessibilityLabel("Impor sampai 6 foto dari galeri")

            Spacer()

            Button {
                shutterTapped()
            } label: {
                ZStack {
                    Circle()
                        .stroke(Color.white, lineWidth: 5)
                        .frame(width: 76, height: 76)
                    Circle()
                        .fill(canShoot ? Color.white : Color.gray)
                        .frame(width: 62, height: 62)
                    if camera.isCapturing {
                        ProgressView()
                            .tint(.black)
                    }
                }
            }
            .disabled(!canShoot)
            .opacity(canShoot || camera.isCapturing ? 1 : 0.55)

            Spacer()

            Button {
                camera.flipCamera()
            } label: {
                Image(systemName: "camera.rotate.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .frame(width: 52, height: 52)
                    .background(Color.white.opacity(0.15), in: Circle())
            }
            .disabled(camera.state != .running)
            .opacity(camera.state == .running ? 1 : 0.4)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 36)
    }

    // MARK: - Aksi

    private func cellTapped(_ index: Int) {
        if model.photos[index] == nil {
            model.selectEmptyCell(index)
        } else {
            dialogIndex = index
        }
    }

    private func shutterTapped() {
        let targetIndex = model.activeIndex
        camera.capturePhoto { image in
            if let image {
                model.fill(image, at: targetIndex)
            } else {
                errorMessage = "Gagal mengambil foto. Coba lagi."
            }
        }
    }

    private func loadPickedPhoto(_ item: PhotosPickerItem, into index: Int) {
        Task { @MainActor in
            do {
                if let data = try await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    model.fill(image.normalizedUpright(), at: index)
                } else {
                    errorMessage = "Foto dari galeri tidak bisa dibaca."
                }
            } catch {
                errorMessage = "Foto dari galeri tidak bisa dibaca."
            }
            pickerItem = nil
        }
    }

    /// Muat foto pilihan multi berurutan (urutan pilihan terjaga),
    /// lalu isi grid mulai dari sel awal.
    private func loadPickedPhotos(_ items: [PhotosPickerItem], startingAt start: Int) {
        Task { @MainActor in
            var images: [UIImage] = []
            var failedCount = 0
            for item in items {
                do {
                    if let data = try await item.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        images.append(image.normalizedUpright())
                    } else {
                        failedCount += 1
                    }
                } catch {
                    failedCount += 1
                }
            }
            if !images.isEmpty {
                model.fillMultiple(images, startingAt: start)
            }
            if failedCount > 0 {
                errorMessage = "\(failedCount) foto dari galeri tidak bisa dibaca."
            }
            pickerItems = []
        }
    }

    private func finishTapped() {
        let image = CollageComposer.compose(photos: model.photos, label: model.label)
        resultItem = ResultItem(image: image, fileURL: writeTempJPEG(image))
    }

    private func writeTempJPEG(_ image: UIImage) -> URL? {
        guard let data = image.jpegData(compressionQuality: 0.92) else {
            return nil
        }
        let safeLabel = model.label.unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" }
            .map { Character($0) }
        let namePart = safeLabel.isEmpty
            ? Self.timestampString()
            : String(safeLabel)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("GridCam-\(namePart).jpg")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    private static func timestampString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }
}

// MARK: - Sel grid

private struct GridCellView: View {
    let photo: GridPhoto?
    let index: Int
    let isActive: Bool
    let isRetake: Bool
    let width: CGFloat
    let height: CGFloat
    let onTap: () -> Void
    let onGalleryTap: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let photo {
                TransformedPhotoView(
                    image: photo.image,
                    scale: photo.scale,
                    offsetX: photo.offsetX,
                    offsetY: photo.offsetY,
                    width: width,
                    height: height
                )
            } else {
                // Sel aktif kosong transparan memperlihatkan preview;
                // sel kosong lain digelapkan supaya aktif menonjol.
                Rectangle()
                    .fill(isActive ? Color.clear : Color.black.opacity(0.35))
                    .frame(width: width, height: height)
            }

            Text("\(index + 1)")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.black.opacity(0.55), in: Capsule())
                .padding(6)
        }
        .frame(width: width, height: height)
        .overlay(alignment: .bottomTrailing) {
            // Tombol galeri per sel: impor gambar langsung ke sel ini.
            Button(action: onGalleryTap) {
                Image(systemName: "photo.on.rectangle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Color.black.opacity(0.55), in: Circle())
            }
            .padding(6)
            .accessibilityLabel("Impor dari galeri ke sel \(index + 1)")
        }
        .overlay(alignment: .bottom) {
            if isRetake {
                Text("Foto ulang")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.yellow, in: Capsule())
                    .padding(.bottom, 8)
            }
        }
        .overlay(
            Rectangle()
                .stroke(
                    isActive ? Color.yellow : Color.white.opacity(0.4),
                    lineWidth: isActive ? 3 : 1
                )
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }
}


/// Tampilan foto dengan transform sel: latar hitam, ukuran dasar
/// aspect-fill dikali scale, pusat digeser offset ternormalisasi,
/// clip ke bingkai. Semantik sama persis dengan CollageComposer.
private struct TransformedPhotoView: View {
    let image: UIImage
    let scale: CGFloat
    let offsetX: CGFloat
    let offsetY: CGFloat
    let width: CGFloat
    let height: CGFloat

    private var displayWidth: CGFloat {
        let base = max(width / max(image.size.width, 1), height / max(image.size.height, 1))
        return image.size.width * base * scale
    }

    private var displayHeight: CGFloat {
        let base = max(width / max(image.size.width, 1), height / max(image.size.height, 1))
        return image.size.height * base * scale
    }

    var body: some View {
        ZStack {
            Color.black
            Image(uiImage: image)
                .resizable()
                .frame(width: displayWidth, height: displayHeight)
                .position(
                    x: width / 2 + offsetX * width,
                    y: height / 2 + offsetY * height
                )
        }
        .frame(width: width, height: height)
        .clipped()
    }
}

// MARK: - Editor atur foto

/// Atur foto per sel ala IG: cubit zoom, geser posisi, Pas/Penuh.
private struct PhotoEditorView: View {
    let photo: GridPhoto
    let cellIndex: Int
    let onSave: (CGFloat, CGFloat, CGFloat) -> Void

    @State private var scale: CGFloat
    @State private var offsetX: CGFloat
    @State private var offsetY: CGFloat
    @State private var pinchBaseScale: CGFloat?
    @State private var dragBaseOffset: (x: CGFloat, y: CGFloat)?
    @Environment(\.dismiss) private var dismiss

    init(
        photo: GridPhoto,
        cellIndex: Int,
        onSave: @escaping (CGFloat, CGFloat, CGFloat) -> Void
    ) {
        self.photo = photo
        self.cellIndex = cellIndex
        self.onSave = onSave
        _scale = State(initialValue: photo.scale)
        _offsetX = State(initialValue: photo.offsetX)
        _offsetY = State(initialValue: photo.offsetY)
    }

    private func clampScale(_ value: CGFloat) -> CGFloat {
        min(max(value, photo.fitScale), 4)
    }

    private func clampOffset(_ value: CGFloat) -> CGFloat {
        min(max(value, -0.6), 0.6)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                GeometryReader { geo in
                    let frameWidth = geo.size.width
                    let frameHeight = frameWidth / 1.2
                    TransformedPhotoView(
                        image: photo.image,
                        scale: scale,
                        offsetX: offsetX,
                        offsetY: offsetY,
                        width: frameWidth,
                        height: frameHeight
                    )
                    .overlay(
                        Rectangle()
                            .stroke(Color.white.opacity(0.5), lineWidth: 1)
                    )
                    .gesture(
                        SimultaneousGesture(
                            MagnificationGesture()
                                .onChanged { value in
                                    if pinchBaseScale == nil {
                                        pinchBaseScale = scale
                                    }
                                    scale = clampScale((pinchBaseScale ?? scale) * value)
                                }
                                .onEnded { _ in
                                    pinchBaseScale = nil
                                },
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    if dragBaseOffset == nil {
                                        dragBaseOffset = (x: offsetX, y: offsetY)
                                    }
                                    let base = dragBaseOffset ?? (x: offsetX, y: offsetY)
                                    offsetX = clampOffset(base.x + value.translation.width / frameWidth)
                                    offsetY = clampOffset(base.y + value.translation.height / frameHeight)
                                }
                                .onEnded { _ in
                                    dragBaseOffset = nil
                                }
                        )
                    )
                }
                .aspectRatio(1.2, contentMode: .fit)

                Text("Cubit untuk zoom, geser untuk atur posisi")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    Button("Pas") {
                        scale = photo.fitScale
                        offsetX = 0
                        offsetY = 0
                    }
                    .buttonStyle(.bordered)

                    Button("Penuh") {
                        scale = 1
                        offsetX = 0
                        offsetY = 0
                    }
                    .buttonStyle(.bordered)

                    Button("Reset") {
                        scale = 1
                        offsetX = 0
                        offsetY = 0
                    }
                    .buttonStyle(.bordered)
                }
                .font(.body.weight(.semibold))

                Spacer(minLength: 0)
            }
            .padding()
            .navigationTitle("Atur Foto Sel \(cellIndex + 1)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Simpan") {
                        onSave(scale, offsetX, offsetY)
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Trapesium banner: sisi atas penuh, sisi bawah menyempit.
private struct TrapezoidShape: Shape {
    let inset: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + inset, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - Sheet keterangan

private struct LabelSheetView: View {
    let initialLabel: String
    let onSave: (String) -> Void

    @State private var draft: String
    @Environment(\.dismiss) private var dismiss

    init(initialLabel: String, onSave: @escaping (String) -> Void) {
        self.initialLabel = initialLabel
        self.onSave = onSave
        _draft = State(initialValue: initialLabel)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("#9-B", text: $draft)
                        .font(.title3.weight(.semibold))
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled(true)
                } footer: {
                    Text("Keterangan tampil sebagai banner di atas tengah kolase, misalnya nama panel #9-B.")
                }

                if !initialLabel.isEmpty {
                    Section {
                        Button("Hapus Keterangan", role: .destructive) {
                            onSave("")
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Keterangan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Simpan") {
                        onSave(draft.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Sheet hasil

private struct ResultSheetView: View {
    let item: ResultItem

    @State private var isSaving = false
    @State private var isSaved = false
    @State private var message: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(uiImage: item.image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color.white.opacity(0.2), lineWidth: 1)
                    )

                HStack(spacing: 14) {
                    Button {
                        saveToPhotos()
                    } label: {
                        if isSaving {
                            ProgressView()
                        } else {
                            Label(
                                isSaved ? "Tersimpan" : "Simpan ke Foto",
                                systemImage: isSaved ? "checkmark.circle.fill" : "square.and.arrow.down"
                            )
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .disabled(isSaving || isSaved)

                    if let fileURL = item.fileURL {
                        ShareLink(item: fileURL) {
                            Label("Bagikan", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.bordered)
                    } else {
                        ShareLink(
                            item: Image(uiImage: item.image),
                            preview: SharePreview(
                                Text("Kolase GridCam"),
                                image: Image(uiImage: item.image)
                            )
                        ) {
                            Label("Bagikan", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .font(.body.weight(.semibold))

                Spacer(minLength: 0)
            }
            .padding()
            .navigationTitle("Hasil Kolase")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") {
                        dismiss()
                    }
                }
            }
            .alert(
                "GridCam",
                isPresented: Binding(
                    get: { message != nil },
                    set: { if !$0 { message = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
        }
    }

    private func saveToPhotos() {
        guard !isSaving, !isSaved else { return }
        isSaving = true
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            DispatchQueue.main.async {
                switch status {
                case .authorized, .limited:
                    PHPhotoLibrary.shared().performChanges({
                        PHAssetChangeRequest.creationRequestForAsset(from: item.image)
                    }) { success, error in
                        DispatchQueue.main.async {
                            isSaving = false
                            if success {
                                isSaved = true
                                message = "Kolase tersimpan di Foto."
                            } else {
                                message = "Gagal menyimpan: \(error?.localizedDescription ?? "kesalahan tidak diketahui")"
                            }
                        }
                    }
                default:
                    isSaving = false
                    message = "Izin menyimpan ke Foto ditolak. Aktifkan izin Foto untuk GridCam di Pengaturan."
                }
            }
        }
    }
}
