import AVFoundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Half-Screen Camera

/// A lightweight AVFoundation camera that lives in a half-height sheet and can
/// expand to full height. Unlike UIImagePickerController it has no system chrome
/// of its own, so the sheet detent and zoom transition stay in control.
struct CameraHalfSheetView: View {
    let onCapture: (Data, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller = CameraHalfController()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            switch controller.status {
            case .running:
                CameraPreviewView(session: controller.session)
                    .ignoresSafeArea()
            case .denied:
                VStack(spacing: 12) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(.white.opacity(0.7))
                    Text("未获得相机权限")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text("请在系统设置中允许 UUSAY 使用相机")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.65))
                    Button("打开设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
                }
            case .idle, .configuring:
                ProgressView()
                    .tint(.white)
            }
        }
        .overlay(alignment: .topLeading) {
            Button {
                controller.stop()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.white.opacity(0.16)))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .padding(.leading, 16)
            .padding(.top, 14)
            .accessibilityLabel("关闭相机")
        }
        .overlay(alignment: .bottom) {
            if controller.status == .running {
                Button {
                    controller.capture { data, name in
                        onCapture(data, name)
                        dismiss()
                    }
                } label: {
                    ZStack {
                        Circle()
                            .strokeBorder(Color.white, lineWidth: 4)
                            .frame(width: 72, height: 72)
                        Circle()
                            .fill(Color.white)
                            .frame(width: 58, height: 58)
                            .scaleEffect(controller.isCapturing ? 0.86 : 1)
                    }
                    .frame(width: 84, height: 84)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(controller.isCapturing)
                .padding(.bottom, 18)
                .accessibilityLabel("拍照")
            }
        }
        .task {
            await controller.start()
        }
        .onDisappear {
            controller.stop()
        }
    }
}

private struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewSurface {
        let view = PreviewSurface()
        view.backgroundColor = .black
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewSurface, context: Context) {
        if uiView.previewLayer.session !== session {
            uiView.previewLayer.session = session
        }
    }

    final class PreviewSurface: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

/// Thread-safe holder so the capture session can be started/stopped off the main thread.
private final class CameraSessionBox: @unchecked Sendable {
    let session = AVCaptureSession()
}

final class CameraHalfController: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    enum Status: Equatable {
        case idle
        case configuring
        case running
        case denied
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var isCapturing = false

    private let box = CameraSessionBox()
    var session: AVCaptureSession { box.session }
    private let photoOutput = AVCapturePhotoOutput()
    private let sessionQueue = DispatchQueue(label: "com.uusay.camera.session")
    private var configured = false
    private var captureCompletion: ((Data, String) -> Void)?

    func start() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard granted else {
                await setStatus(.denied)
                return
            }
        default:
            await setStatus(.denied)
            return
        }

        await setStatus(.configuring)
        configureIfNeeded()
        let box = self.box
        sessionQueue.async {
            if !box.session.isRunning {
                box.session.startRunning()
            }
        }
        await setStatus(.running)
    }

    func stop() {
        let box = self.box
        sessionQueue.async {
            if box.session.isRunning {
                box.session.stopRunning()
            }
        }
    }

    private func configureIfNeeded() {
        guard !configured else { return }
        configured = true
        let session = box.session
        session.beginConfiguration()
        session.sessionPreset = .photo

        let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(for: .video)
        if let device, let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
            session.addInput(input)
        }
        if session.canAddOutput(photoOutput) {
            session.addOutput(photoOutput)
        }
        photoOutput.maxPhotoQualityPrioritization = .balanced
        session.commitConfiguration()
    }

    @MainActor
    private func setStatus(_ newStatus: Status) {
        status = newStatus
    }

    func capture(completion: @escaping (Data, String) -> Void) {
        guard !isCapturing else { return }
        isCapturing = true
        captureCompletion = completion
        let settings = AVCapturePhotoSettings()
        settings.photoQualityPrioritization = .balanced
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let completion = captureCompletion
        captureCompletion = nil
        let jpeg: Data?
        if let data = photo.fileDataRepresentation(), let image = UIImage(data: data) {
            jpeg = image.uusayJPEGData(quality: 0.86)
        } else {
            jpeg = nil
        }
        DispatchQueue.main.async {
            self.isCapturing = false
            guard let jpeg else { return }
            let name = "photo_\(Int(Date().timeIntervalSince1970)).jpg"
            completion?(jpeg, name)
        }
    }
}

// MARK: - Half-Screen Photos Picker

/// Inline PhotosPicker embedded in a custom half-height sheet. The picker's own
/// navigation accessory is hidden so the sheet detent, rounded corners, close
/// button, and zoom transition all belong to our presentation.
/// Apple's own out-of-process Photos picker (`PHPickerViewController`) hosted
/// in a half-height sheet. This is the only way to get the genuine system
/// search / albums / Cancel / Add UI, the system privacy onboarding, Photos
/// Face ID unlocking, and a real confirmation step. The previous inline
/// PhotosPicker hid the native bars and disabled selection actions while
/// keeping the non-continuous selection behavior, so the binding never
/// received taps (and the custom Add button stayed unavailable).
struct NativePhotoPickerSheet: UIViewControllerRepresentable {
    let onPick: ([PendingAttachment]) -> Void
    let onClose: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selectionLimit = 10
        config.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {
        context.coordinator.parent = self
    }

    @MainActor
    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        var parent: NativePhotoPickerSheet

        init(_ parent: NativePhotoPickerSheet) {
            self.parent = parent
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            let onPick = parent.onPick
            let onClose = parent.onClose
            // Close immediately so the sheet dismisses exactly when the user taps
            // the native Add/Cancel button; providers can still load afterwards.
            onClose()
            guard !results.isEmpty else { return }
            let providers = results.map(\.itemProvider)
            Task { @MainActor in
                var attachments: [PendingAttachment] = []
                for (index, provider) in providers.enumerated() {
                    guard let raw = await Self.loadImageData(from: provider) else { continue }
                    let data = UIImage(data: raw)?.uusayJPEGData() ?? raw
                    guard !data.isEmpty else { continue }
                    let name = "img_\(Int(Date().timeIntervalSince1970))_\(index)_\(Int.random(in: 100...999)).jpg"
                    attachments.append(PendingAttachment(
                        filename: name,
                        data: data,
                        isImage: true,
                        mimeType: "image/jpeg"
                    ))
                }
                if !attachments.isEmpty {
                    onPick(attachments)
                }
            }
        }

        private static func loadImageData(from provider: NSItemProvider) async -> Data? {
            await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
                guard provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) else {
                    continuation.resume(returning: nil)
                    return
                }
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    continuation.resume(returning: data)
                }
            }
        }
    }
}
