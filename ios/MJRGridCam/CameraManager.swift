import AVFoundation
import SwiftUI
import UIKit

enum CameraState: Equatable {
    case idle
    case running
    case denied
    case unavailable
}

/// Mengelola AVCaptureSession: izin, konfigurasi input/output,
/// flash, flip kamera, dan jepret foto.
///
/// Semua state yang dibaca UI terisolasi di MainActor. Konfigurasi
/// session dan start/stop berjalan di `sessionQueue` supaya tidak
/// memblokir UI. Callback delegate foto datang di queue mana pun,
/// lalu dilompatkan ke MainActor sebelum menyentuh state.
@MainActor
final class CameraManager: NSObject, ObservableObject {
    @Published private(set) var state: CameraState = .idle
    @Published private(set) var flashMode: AVCaptureDevice.FlashMode = .off
    @Published private(set) var position: AVCaptureDevice.Position = .back
    @Published private(set) var hasFlash = false
    @Published private(set) var isCapturing = false

    // nonisolated: session dan kawan-kawan diakses dari sessionQueue,
    // bukan MainActor. videoInput/isConfigured hanya disentuh dari
    // sessionQueue, jadi aman tanpa isolasi aktor.
    nonisolated let session = AVCaptureSession()

    private nonisolated let photoOutput = AVCapturePhotoOutput()
    private nonisolated let sessionQueue = DispatchQueue(label: "com.bangmujer.mjrgridcam.session")

    private nonisolated(unsafe) var videoInput: AVCaptureDeviceInput?
    private nonisolated(unsafe) var isConfigured = false

    private var pendingCompletion: ((UIImage?) -> Void)?

    // MARK: - Lifecycle

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndRun()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor in
                    guard let self else { return }
                    if granted {
                        self.configureAndRun()
                    } else {
                        self.state = .denied
                    }
                }
            }
        default:
            state = .denied
        }
    }

    func stop() {
        let session = self.session
        sessionQueue.async {
            if session.isRunning {
                session.stopRunning()
            }
        }
        if state == .running {
            state = .idle
        }
    }

    private func configureAndRun() {
        let desiredPosition = position
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured {
                guard self.configureSession(position: desiredPosition) else {
                    Task { @MainActor in
                        self.state = .unavailable
                    }
                    return
                }
                self.isConfigured = true
            }
            if !self.session.isRunning {
                self.session.startRunning()
            }
            let deviceHasFlash = self.videoInput?.device.hasFlash ?? false
            Task { @MainActor in
                self.hasFlash = deviceHasFlash
                if !deviceHasFlash {
                    self.flashMode = .off
                }
                self.state = .running
            }
        }
    }

    /// Harus dipanggil dari sessionQueue.
    private nonisolated func configureSession(position: AVCaptureDevice.Position) -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }

        if session.canSetSessionPreset(.photo) {
            session.sessionPreset = .photo
        }

        guard let device = Self.cameraDevice(position: position),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input),
              session.canAddOutput(photoOutput) else {
            return false
        }
        session.addInput(input)
        session.addOutput(photoOutput)
        videoInput = input
        return true
    }

    private nonisolated static func cameraDevice(position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) {
            return device
        }
        return AVCaptureDevice.default(for: .video)
    }

    // MARK: - Kontrol

    func cycleFlashMode() {
        guard hasFlash else { return }
        switch flashMode {
        case .off:
            flashMode = .on
        case .on:
            flashMode = .auto
        default:
            flashMode = .off
        }
    }

    func flipCamera() {
        guard state == .running else { return }
        let newPosition: AVCaptureDevice.Position = position == .back ? .front : .back
        position = newPosition

        sessionQueue.async { [weak self] in
            guard let self else { return }
            let success = self.replaceInput(position: newPosition)
            let deviceHasFlash = self.videoInput?.device.hasFlash ?? false
            let actualPosition = self.videoInput?.device.position ?? newPosition
            Task { @MainActor in
                self.hasFlash = deviceHasFlash
                if !deviceHasFlash {
                    self.flashMode = .off
                }
                if !success {
                    self.position = actualPosition
                }
            }
        }
    }

    /// Harus dipanggil dari sessionQueue. Mengembalikan false kalau
    /// kamera tujuan tidak bisa dipakai (input lama dipasang lagi).
    private nonisolated func replaceInput(position: AVCaptureDevice.Position) -> Bool {
        guard let device = Self.cameraDevice(position: position),
              device.position == position,
              let newInput = try? AVCaptureDeviceInput(device: device) else {
            return false
        }

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        let oldInput = videoInput
        if let oldInput {
            session.removeInput(oldInput)
        }
        if session.canAddInput(newInput) {
            session.addInput(newInput)
            videoInput = newInput
            return true
        }
        if let oldInput, session.canAddInput(oldInput) {
            session.addInput(oldInput)
        }
        return false
    }

    // MARK: - Jepret

    func capturePhoto(completion: @escaping (UIImage?) -> Void) {
        guard state == .running, !isCapturing else {
            completion(nil)
            return
        }
        isCapturing = true
        pendingCompletion = completion

        if let connection = photoOutput.connection(with: .video) {
            if connection.isVideoOrientationSupported {
                connection.videoOrientation = .portrait
            }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = position == .front
            }
        }

        let settings = AVCapturePhotoSettings()
        if hasFlash {
            settings.flashMode = flashMode
        }
        photoOutput.capturePhoto(with: settings, delegate: self)
    }
}

extension CameraManager: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        var image: UIImage?
        if error == nil, let data = photo.fileDataRepresentation(),
           let rawImage = UIImage(data: data) {
            image = rawImage.normalizedUpright()
        }
        let capturedImage = image
        Task { @MainActor in
            self.isCapturing = false
            let completion = self.pendingCompletion
            self.pendingCompletion = nil
            completion?(capturedImage)
        }
    }
}

// MARK: - Preview

/// UIView yang backing layer-nya AVCaptureVideoPreviewLayer,
/// jadi layer selalu mengikuti ukuran view.
final class CameraPreviewUIView: UIView {
    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var previewLayer: AVCaptureVideoPreviewLayer {
        // layerClass di atas menjamin tipe ini.
        layer as! AVCaptureVideoPreviewLayer
    }
}

struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> CameraPreviewUIView {
        let view = CameraPreviewUIView()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        applyOrientation(to: view)
        return view
    }

    func updateUIView(_ uiView: CameraPreviewUIView, context: Context) {
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
        uiView.previewLayer.videoGravity = .resizeAspectFill
        applyOrientation(to: uiView)
    }

    private func applyOrientation(to view: CameraPreviewUIView) {
        if let connection = view.previewLayer.connection,
           connection.isVideoOrientationSupported {
            connection.videoOrientation = .portrait
        }
    }
}
