import AVFoundation
import SwiftUI
import UIKit

final class CameraPreviewUIView: UIView {
    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }
}

struct QrCameraScannerView: UIViewRepresentable {
    let onScanned: (String) -> Void
    let onError: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onScanned: onScanned, onError: onError)
    }

    func makeUIView(context: Context) -> CameraPreviewUIView {
        let view = CameraPreviewUIView()
        view.backgroundColor = .black
        view.previewLayer.videoGravity = .resizeAspectFill
        view.previewLayer.session = context.coordinator.session
        context.coordinator.start()
        return view
    }

    func updateUIView(_ uiView: CameraPreviewUIView, context: Context) {
        context.coordinator.onScanned = onScanned
        context.coordinator.onError = onError
    }

    static func dismantleUIView(_ uiView: CameraPreviewUIView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let session = AVCaptureSession()
        private let sessionQueue = DispatchQueue(label: "com.packablock.keyturn.camera")
        private var isConfigured = false
        private var hasEmitted = false
        var onScanned: (String) -> Void
        var onError: (String) -> Void

        init(onScanned: @escaping (String) -> Void, onError: @escaping (String) -> Void) {
            self.onScanned = onScanned
            self.onError = onError
        }

        func start() {
            sessionQueue.async { [weak self] in
                guard let self else { return }
                if !self.isConfigured {
                    guard self.configureSession() else { return }
                    self.isConfigured = true
                }
                if !self.session.isRunning {
                    self.session.startRunning()
                }
            }
        }

        func stop() {
            sessionQueue.async { [weak self] in
                guard let self else { return }
                if self.session.isRunning {
                    self.session.stopRunning()
                }
            }
        }

        private func configureSession() -> Bool {
            session.beginConfiguration()
            defer { session.commitConfiguration() }

            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video) else {
                emitError("No camera device available.")
                return false
            }

            let input: AVCaptureDeviceInput
            do {
                input = try AVCaptureDeviceInput(device: device)
            } catch {
                emitError("Unable to access camera: \(error.localizedDescription)")
                return false
            }

            guard session.canAddInput(input) else {
                emitError("Unable to configure camera input.")
                return false
            }
            session.addInput(input)

            let metadataOutput = AVCaptureMetadataOutput()
            guard session.canAddOutput(metadataOutput) else {
                emitError("Unable to configure QR scanner output.")
                return false
            }
            session.addOutput(metadataOutput)
            metadataOutput.setMetadataObjectsDelegate(self, queue: .main)

            guard metadataOutput.availableMetadataObjectTypes.contains(.qr) else {
                emitError("QR code scanning is not supported on this camera.")
                return false
            }
            metadataOutput.metadataObjectTypes = [.qr]
            return true
        }

        private func emitError(_ message: String) {
            DispatchQueue.main.async { [weak self] in
                self?.onError(message)
            }
        }

        func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard !hasEmitted else { return }
            guard let code = metadataObjects
                .compactMap({ $0 as? AVMetadataMachineReadableCodeObject })
                .first(where: { $0.type == .qr })?
                .stringValue?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                !code.isEmpty else {
                return
            }

            hasEmitted = true
            stop()
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onScanned(code)
        }
    }
}
