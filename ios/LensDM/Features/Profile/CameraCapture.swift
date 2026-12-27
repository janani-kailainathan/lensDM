import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Something to take with the camera, for a post or the ID check.
enum Capture: Identifiable, Hashable {
    case photo, front, back
    /// A selfie video, in which the person says the code.
    case video(code: String)
    var id: Self { self }
    var isVideo: Bool { if case .video = self { true } else { false } }

    /// Asking a camera for something it can't do would crash the app. The
    /// simulator's, for one, takes photos but no videos.
    var hasCamera: Bool {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "ldLibrary") { return false }
        #endif
        let type = isVideo ? UTType.movie : .image
        return UIImagePickerController.isSourceTypeAvailable(.camera)
            && UIImagePickerController.availableMediaTypes(for: .camera)?.contains(type.identifier) == true
    }

    /// Asks for the camera, and the microphone for a video. Returns the one
    /// that was refused, now or before.
    static func refused(video: Bool) async -> Access? {
        guard await AVCaptureDevice.requestAccess(for: .video) else { return .camera }
        if video, await !AVCaptureDevice.requestAccess(for: .audio) { return .microphone }
        return nil
    }
}

/// What iOS asks about only once. After a no, it can only be turned on in Settings.
enum Access { case camera, microphone }

extension View {
    /// Says what is off, and opens the app's page in Settings.
    func accessAlert(_ refused: Binding<Access?>, onLeaving: @escaping () -> Void = {}) -> some View {
        modifier(AccessAlert(refused: refused, onLeaving: onLeaving))
    }
}

private struct AccessAlert: ViewModifier {
    @Binding var refused: Access?
    let onLeaving: () -> Void
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content.alert(refused == .microphone ? tr("The microphone is off for LensDM") : tr("The camera is off for LensDM"),
                      isPresented: Binding { refused != nil } set: { if !$0 { refused = nil } }) {
            Button("Not now", role: .cancel) {}
            Button("Open Settings") {
                onLeaving()
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        } message: {
            Text("iOS asks only once. Turn it on in Settings, then come back.")
        }
    }
}

enum Captured {
    case photo(Data)
    case video(URL)
}

/// The iPhone's own camera. While recording, the code stays on the screen.
struct CameraCapture: UIViewControllerRepresentable {
    let capture: Capture
    /// Nil when cancelled.
    let done: (Captured?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        if case let .video(code) = capture {
            picker.mediaTypes = [UTType.movie.identifier]
            picker.cameraCaptureMode = .video
            picker.videoQuality = .typeHigh
            picker.videoMaximumDuration = 20
            if UIImagePickerController.isCameraDeviceAvailable(.front) { picker.cameraDevice = .front }
            let host = UIHostingController(rootView: CodeOverlay(code: code))
            context.coordinator.overlay = host
            let overlay = host.view!
            overlay.backgroundColor = .clear
            overlay.isUserInteractionEnabled = false // the camera's buttons are under it
            overlay.frame = picker.view.bounds
            overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            picker.cameraOverlayView = overlay
        } else {
            picker.mediaTypes = [UTType.image.identifier]
        }
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (Captured?) -> Void
        var overlay: UIViewController?
        init(done: @escaping (Captured?) -> Void) { self.done = done }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let url = info[.mediaURL] as? URL {
                done(.video(url))
            } else {
                done((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.95).map(Captured.photo))
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}

private struct CodeOverlay: View {
    let code: String

    var body: some View {
        VStack(spacing: 4) {
            Text("Say this code, then turn your head left and right").font(.footnote)
            Text(code.map(String.init).joined(separator: " ")).font(.system(size: 40, weight: .bold)).monospacedDigit()
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.black.opacity(0.6)))
        .padding(.top, 110)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

#if DEBUG
/// With `-ldLibrary YES`, or without a camera that can do it, files come from the photo library.
struct LibraryMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let copy = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mov")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return LibraryMovie(url: copy)
        }
    }
}
#endif
