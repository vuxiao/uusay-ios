import SwiftUI
import UIKit
import VisionKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - Downsampling Helper (off-main thumbnail decode)

/// 用 ImageIO 直接按目标像素解码缩略图，返回可跨并发域传递的 Data。
/// 输入岛的附件缩略图不再在 SwiftUI body 里对 2048px 原图反复 `UIImage(data:)` 全尺寸解码，
/// 避免每敲一个字都重解 10 张大图造成卡顿与内存峰值。
public enum ImageDownsampler {
    public static func thumbnailJPEG(from data: Data, maxPixel: CGFloat) -> Data? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxPixel.rounded())
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        let mutable = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutable as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let encodeOptions: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.82]
        CGImageDestinationAddImage(destination, cgImage, encodeOptions as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return mutable as Data
    }
}

// MARK: - Image Downscale / Transcode Helper

public extension UIImage {
    /// 等比缩放到最长边不超过 `maxDimension` 后转成 JPEG。
    /// 相册里的原图常见为 HEIC / 12MP+（单张 3~5 MB），直接按 `.jpg` 上传会导致
    /// 文件名、MIME 与实际字节不符（HEIC 伪装成 JPEG），部分上游模型会直接拒收，也会拖慢上传。
    func uusayJPEGData(maxDimension: CGFloat = 1600, quality: CGFloat = 0.78) -> Data? {
        let longest = max(size.width, size.height)
        guard longest > 0 else { return nil }
        if longest <= maxDimension {
            return jpegData(compressionQuality: quality)
        }
        let ratio = maxDimension / longest
        let target = CGSize(width: floor(size.width * ratio), height: floor(size.height * ratio))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        let resized = renderer.image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: quality)
    }
}

// MARK: - Camera Picker

public struct CameraPickerView: UIViewControllerRepresentable {
    public let onCapture: (Data, String) -> Void
    @Environment(\.dismiss) private var dismiss

    public init(onCapture: @escaping (Data, String) -> Void) {
        self.onCapture = onCapture
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    public func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    public final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let parent: CameraPickerView
        init(parent: CameraPickerView) { self.parent = parent }

        public func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage,
               let data = image.uusayJPEGData(quality: 0.86) {
                let name = "photo_\(Int(Date().timeIntervalSince1970)).jpg"
                parent.onCapture(data, name)
            }
            parent.dismiss()
        }

        public func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

// MARK: - VisionKit Document Scanner

public struct DocumentScannerView: UIViewControllerRepresentable {
    public let onScan: ([Data]) -> Void
    @Environment(\.dismiss) private var dismiss

    public init(onScan: @escaping ([Data]) -> Void) {
        self.onScan = onScan
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let vc = VNDocumentCameraViewController()
        vc.delegate = context.coordinator
        return vc
    }

    public func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    public final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: DocumentScannerView
        init(parent: DocumentScannerView) { self.parent = parent }

        public func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            var pages: [Data] = []
            for idx in 0..<scan.pageCount {
                if let jpeg = scan.imageOfPage(at: idx).jpegData(compressionQuality: 0.85) {
                    pages.append(jpeg)
                }
            }
            parent.onScan(pages)
            parent.dismiss()
        }

        public func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.dismiss()
        }

        public func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            parent.dismiss()
        }
    }
}

// MARK: - Image Lightbox

public struct ImageLightboxView: View {
    let data: Data
    let filename: String
    @Environment(\.dismiss) private var dismiss

    public init(data: Data, filename: String) {
        self.data = data
        self.filename = filename
    }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            if let uiImage = UIImage(data: data) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding()
            }
            HStack {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Color.white.opacity(0.18)))
                }
                Spacer()
                Text(filename)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                Spacer()
                Color.clear.frame(width: 44, height: 44)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
        }
    }
}
