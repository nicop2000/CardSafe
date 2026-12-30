#if os(macOS)
import AVFoundation
import SwiftUI
import Vision

/// The camera of the Mac, or an iPhone that serves as one, looking for QR codes and handing on what each one says.
struct CodeScanner: NSViewRepresentable {
    static var isSupported: Bool { AVCaptureDevice.default(for: .video) != nil }
    static var isAvailable: Bool { isSupported }

    let onCode: (String) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let preview = AVCaptureVideoPreviewLayer(session: context.coordinator.session)
        preview.videoGravity = .resizeAspectFill
        view.layer = preview
        view.wantsLayer = true
        context.coordinator.start()
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.onCode = onCode
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.stop()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onCode: onCode)
    }

    final class Coordinator: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
        let session = AVCaptureSession()
        /// Used on the main thread only.
        var onCode: (String) -> Void
        /// The session and `lastCode` belong to this queue.
        private let queue = DispatchQueue(label: "CardSafe.scanner")
        private var lastCode: String?

        init(onCode: @escaping (String) -> Void) {
            self.onCode = onCode
        }

        func start() {
            queue.async { [self] in
                guard let camera = AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return }
                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                output.setSampleBufferDelegate(self, queue: queue)
                guard session.canAddOutput(output) else { return }
                session.addInput(input)
                session.addOutput(output)
                session.startRunning()
            }
        }

        func stop() {
            queue.async { [self] in session.stopRunning() }
        }

        func captureOutput(_ output: AVCaptureOutput, didOutput frame: CMSampleBuffer, from connection: AVCaptureConnection) {
            let request = VNDetectBarcodesRequest()
            request.symbologies = [.qr]
            try? VNImageRequestHandler(cmSampleBuffer: frame).perform([request])
            // A code in view is told once and not with every frame.
            guard let code = request.results?.compactMap(\.payloadStringValue).first, code != lastCode else { return }
            lastCode = code
            DispatchQueue.main.async { [self] in onCode(code) }
        }
    }
}
#endif
