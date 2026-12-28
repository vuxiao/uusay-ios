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
    let layoutOnly: Bool
    let onCapture: (Data, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var controller = CameraHalfController()

    init(layoutOnly: Bool = false, onCapture: @escaping (Data, String) -> Void) {
        self.layoutOnly = layoutOnly
        self.onCapture = onCapture
    }

    var body: some View {
        GeometryReader { geo in
            let bottomInset = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .first(where: \.isKeyWindow)?.safeAreaInsets.bottom ?? 0
            let cardHeight = geo.size.height * 0.62

            ZStack(alignment: .bottom) {
                Color.black
                    .opacity(0.30)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { closeCamera() }

                // Custom bottom card instead of a native sheet: on iOS 26 a
                // sheet detaches from the screen edges and leaves a light gap
                // under the camera. This card is pinned to the true screen
                // bottom so the black surface runs edge to edge.
                ZStack {
                    Color.black

                    switch controller.status {
                    case .running:
                        CameraPreviewView(session: controller.session)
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
                .frame(maxWidth: .infinity)
                .frame(height: cardHeight)
                .background(Color.black)
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: UUSAYRadius.xxl,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: UUSAYRadius.xxl,
                        style: .continuous
                    )
                )
                .overlay(alignment: .topLeading) {
                    Button {
                        closeCamera()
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
                                closeCamera()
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
                        .padding(.bottom, bottomInset + 16)
                        .accessibilityLabel("拍照")
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("camera.card")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
        .ignoresSafeArea()
        .presentationBackground(.clear)
        .task {
            guard !layoutOnly else { return }
            await controller.start()
        }
        .onDisappear {
            controller.stop()
        }
    }

    private func closeCamera() {
        controller.stop()
        dismiss()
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
        if error == nil, let data = photo.fileDataRepresentation(), let image = UIImage(data: data) {
            jpeg = image.uusayJPEGData(maxDimension: 1600, quality: 0.78)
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

// MARK: - Reliable Files Picker (direct UIKit presentation, asCopy)

/// `UIDocumentPickerViewController` is a standalone system view controller. Wrapping
/// it as a child of a SwiftUI `.sheet` creates a double-modal hierarchy where the
/// picker's Open/Done action can fail to return URLs on device. Presenting it
/// directly from the key window's top view controller gives the picker its real
/// navigation stack, Cancel/Open buttons and delegate callbacks.
@MainActor
final class DocumentPickerPresenter: NSObject, UIDocumentPickerDelegate {
    private var completion: ((Result<[URL], Error>) -> Void)?
    private var activePicker: UIDocumentPickerViewController?

    func present(allowsMultipleSelection: Bool, completion: @escaping (Result<[URL], Error>) -> Void) {
        guard activePicker == nil else { return }
        guard let presenter = Self.topViewController() else {
            completion(.failure(DocumentPickerPresentationError.noPresenter))
            return
        }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.shouldShowFileExtensions = true
        picker.delegate = self
        activePicker = picker
        self.completion = completion
        presenter.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        finish(.success(urls), controller: controller)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finish(.failure(CancellationError()), controller: controller)
    }

    private func finish(_ result: Result<[URL], Error>, controller: UIDocumentPickerViewController) {
        let callback = completion
        completion = nil
        activePicker = nil
        if controller.presentingViewController != nil {
            controller.dismiss(animated: true) {
                callback?(result)
            }
        } else {
            DispatchQueue.main.async {
                callback?(result)
            }
        }
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

enum DocumentPickerPresentationError: LocalizedError {
    case noPresenter

    var errorDescription: String? {
        switch self {
        case .noPresenter: return "当前无法打开文件选择器"
        }
    }
}
