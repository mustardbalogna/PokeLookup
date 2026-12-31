@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import CoreGraphics
import Foundation
import SwiftUI
import UIKit

nonisolated struct BinderFrame: Sendable {
    var pockets: [Pocket] = []
    var image: CGImage?
    var size: CGSize = .zero
    var layout: BinderLayout = .auto
}

struct BinderCamera: UIViewRepresentable {
    let layout: BinderLayout
    let running: Bool
    let onFrame: (BinderFrame) -> Void
    let onError: (String?) -> Void

    func makeUIView(context: Context) -> BinderPreview {
        let preview = BinderPreview()
        preview.videoLayer.videoGravity = .resizeAspectFill
        preview.videoLayer.session = preview.pipeline.session
        return preview
    }

    func updateUIView(_ view: BinderPreview, context: Context) {
        view.onFrame = onFrame
        view.onError = onError
        view.update(layout: layout, running: running)
    }

    static func dismantleUIView(_ view: BinderPreview, coordinator: ()) {
        view.update(layout: .auto, running: false)
    }
}

final class BinderPreview: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var videoLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    let pipeline = VideoPipeline()
    var onFrame: ((BinderFrame) -> Void)?
    var onError: ((String?) -> Void)?
    private var active = false
    private var mode: BinderLayout = .auto
    private var lastSize: CGSize = .zero
    private var lastOrientation: AVCaptureVideoOrientation?
    private var generation = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        update(layout: mode, running: active)
    }

    func update(layout: BinderLayout, running: Bool) {
        let orientation: AVCaptureVideoOrientation
        switch window?.windowScene?.interfaceOrientation {
        case .landscapeLeft: orientation = .landscapeLeft
        case .landscapeRight: orientation = .landscapeRight
        case .portraitUpsideDown: orientation = .portraitUpsideDown
        default: orientation = .portrait
        }
        guard running != active || mode != layout || lastSize != bounds.size || orientation != lastOrientation else { return }
        active = running
        mode = layout
        lastSize = bounds.size
        lastOrientation = orientation
        generation += 1
        let ticket = generation
        guard running, bounds.width > 0, bounds.height > 0 else {
            pipeline.stop()
            return
        }
        Task { [weak self] in
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            guard let self, self.active, self.generation == ticket else { return }
            guard granted else {
                self.onError?("Allow camera access in Settings to scan a binder.")
                return
            }
            self.onError?(nil)
            self.pipeline.start(size: self.lastSize, orientation: orientation, layout: layout) { [weak self] result in
                guard let self, self.generation == ticket else { return }
                if self.videoLayer.connection?.videoOrientation != orientation {
                    self.videoLayer.connection?.videoOrientation = orientation
                }
                if let result {
                    self.onFrame?(result)
                    self.onError?(nil)
                } else {
                    self.onError?("Couldn’t read the camera. Try again or use manual lookup.")
                }
            }
        }
    }
}

// Session configuration, frame delivery and Vision run on the same serial
// queue. AVFoundation drops late frames instead of building a work backlog.
nonisolated final class VideoPipeline: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "pokelookup.binder", qos: .userInitiated)
    private let vision = BinderVision()
    private var receive: (@MainActor @Sendable (BinderFrame?) -> Void)?
    private var size = CGSize.zero
    private var layout = BinderLayout.auto
    private var lastTime = -Double.infinity

    private func configure() throws {
        guard session.outputs.isEmpty else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if session.canSetSessionPreset(.hd4K3840x2160) {
            session.sessionPreset = .hd4K3840x2160
        } else if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
        }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        else { throw URLError(.resourceUnavailable) }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw URLError(.resourceUnavailable) }
        session.addInput(input)
        guard session.canAddOutput(output) else {
            session.removeInput(input)
            throw URLError(.resourceUnavailable)
        }
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        session.addOutput(output)
    }

    func start(size: CGSize, orientation: AVCaptureVideoOrientation, layout: BinderLayout,
               receive: @escaping @MainActor @Sendable (BinderFrame?) -> Void) {
        queue.async {
            do {
                try self.configure()
                self.size = size
                self.layout = layout
                self.receive = receive
                self.vision.reset()
                self.lastTime = -.infinity
                self.output.connection(with: .video)?.videoOrientation = orientation
                if !self.session.isRunning { self.session.startRunning() }
            } catch {
                DispatchQueue.main.async { receive(nil) }
            }
        }
    }

    func stop() {
        queue.async {
            self.receive = nil
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        guard time - lastTime >= 0.32, let receive,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastTime = time
        do {
            let (pockets, image) = try vision.scan(buffer, view: size, layout: layout)
            let frame = BinderFrame(pockets: pockets, image: image, size: size, layout: layout)
            DispatchQueue.main.async { receive(frame) }
        } catch {
            DispatchQueue.main.async { receive(nil) }
        }
    }
}
