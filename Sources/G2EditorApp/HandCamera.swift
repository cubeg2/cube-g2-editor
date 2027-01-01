// HandCamera.swift
// Hand Control: the camera and the hand tracking of macOS (Vision). Gives the `HandReading` of
// each hand in every picture; what a hand does with the knobs is decided in `HandMorphControl`. Nothing is
// saved and nothing leaves the Mac → [[Docs/ui/hand-control]].

import AVFoundation
import G2EditorCore
import Observation
import Vision

/// What tracking found in one picture.
struct HandPicture: Sendable {
    struct Seen: Sendable {
        let reading: HandReading
        /// Joints for the drawing over the preview: 0…1 of the picture, origin at the top left.
        let joints: [CGPoint]
        /// Middle of the palm, the point that turns the knobs; like `joints`.
        var palm: CGPoint {
            CGPoint(x: 1 - reading.x, y: 1 - reading.y)
        }
    }

    let hands: [Seen]
    let time: Double
    /// Width / height of the picture itself.
    let aspect: Double
}

@MainActor
@Observable
final class HandCamera {
    enum State: Equatable {
        case off
        case starting
        case running
        case failed(String)
    }

    private(set) var state = State.off
    private(set) var cameras: [AVCaptureDevice] = []
    private(set) var hands: [HandPicture.Seen] = []
    private(set) var aspect = 16.0 / 9

    /// The live picture, mirrored so the hand moves the way it does in a mirror. Joined to the
    /// session before the camera starts: joined later, it puts the camera back to its own
    /// format, another shape than the one chosen here.
    @ObservationIgnored private(set) lazy var preview: AVCaptureVideoPreviewLayer = {
        let layer = AVCaptureVideoPreviewLayer(session: tracker.session)
        layer.videoGravity = .resizeAspect
        return layer
    }()

    @ObservationIgnored var onPicture: ((HandPicture) -> Void)?
    /// Made at the first start: the window makes this object again with every drawing of its parent.
    @ObservationIgnored private lazy var tracker = HandTracker()
    /// Counts starts and stops, so an answer from before a stop is not taken for a new one.
    @ObservationIgnored private var run = 0

    func refreshCameras() {
        cameras = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .continuityCamera, .deskViewCamera, .external],
            mediaType: .video, position: .unspecified
        ).devices
    }

    /// `id` = the camera chosen last time; the first one found when it is not there.
    func start(cameraID id: String) async {
        // Without this text macOS closes the program instead of asking (a copy run from Terminal).
        guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil else {
            state = .failed("The camera works only in the finished app, not in a copy run from Xcode or Terminal.")
            return
        }
        run += 1
        let current = run
        state = .starting
        let allowed = await AVCaptureDevice.requestAccess(for: .video)
        guard current == run else { return }
        guard allowed else {
            state = .failed("macOS blocks the camera for the editor. "
                + "Allow it in System Settings ▸ Privacy & Security ▸ Camera.")
            return
        }
        refreshCameras()
        guard let camera = cameras.first(where: { $0.uniqueID == id }) ?? cameras.first else {
            state = .failed("No camera found.")
            return
        }
        _ = preview
        let size = await tracker.start(cameraID: camera.uniqueID) { [weak self] picture in
            Task { @MainActor in self?.show(picture, of: current) }
        }
        guard current == run else { return }
        guard let size else {
            state = .failed("\(camera.localizedName) does not open. Another app may be using it.")
            return
        }
        aspect = size
        if let connection = preview.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        state = .running
    }

    /// Looking for a second hand costs time in every picture, so only when it has a morph.
    func look(for hands: Int) {
        tracker.look(for: hands)
    }

    func stop() {
        run += 1
        tracker.stop()
        hands = []
        state = .off
    }

    private func show(_ picture: HandPicture, of source: Int) {
        guard source == run else { return }
        hands = picture.hands
        if aspect != picture.aspect { aspect = picture.aspect }
        onPicture?(picture)
    }
}

/// The part that works away from the main thread. `session` is set up on `sessionQueue`,
/// everything else is touched only on `pictureQueue`.
private final class HandTracker: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "hand.session", qos: .userInitiated)
    private let pictureQueue = DispatchQueue(label: "hand.pictures", qos: .userInteractive)
    private let output = AVCaptureVideoDataOutput()
    private let request = VNDetectHumanHandPoseRequest()
    private var onPicture: ((HandPicture) -> Void)?

    /// A joint seen less surely than this is not used.
    private static let leastConfidence: Float = 0.3
    private static let knuckles: [VNHumanHandPoseObservation.JointName] = [.indexMCP, .middleMCP, .ringMCP, .littleMCP]
    private static let outerTips: [VNHumanHandPoseObservation.JointName] = [.ringTip, .littleTip]

    override init() {
        super.init()
        request.maximumHandCount = 1
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
        output.setSampleBufferDelegate(self, queue: pictureQueue)
    }

    /// Gives width / height of the picture, or nil when the camera does not open.
    func start(cameraID: String, onPicture: @escaping (HandPicture) -> Void) async -> Double? {
        pictureQueue.async { self.onPicture = onPicture }
        return await withCheckedContinuation { done in
            sessionQueue.async {
                done.resume(returning: AVCaptureDevice(uniqueID: cameraID).flatMap(self.open))
            }
        }
    }

    func look(for hands: Int) {
        pictureQueue.async { self.request.maximumHandCount = min(2, max(1, hands)) }
    }

    func stop() {
        pictureQueue.async { self.onPicture = nil }
        sessionQueue.async {
            self.session.stopRunning()
            self.session.inputs.forEach(self.session.removeInput)
        }
    }

    private func open(_ camera: AVCaptureDevice) -> Double? {
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        guard let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else {
            session.commitConfiguration()
            return nil
        }
        session.addInput(input)
        if !session.outputs.contains(output), session.canAddOutput(output) { session.addOutput(output) }
        let format = Self.bestFormat(of: camera)
        Self.apply(format, to: camera, fastest: false)
        session.commitConfiguration()
        session.startRunning()
        // Again after the start, which can reset both.
        Self.apply(format, to: camera, fastest: true)
        guard session.isRunning else { return nil }
        let size = CMVideoFormatDescriptionGetDimensions(camera.activeFormat.formatDescription)
        return size.height > 0 ? Double(size.width) / Double(size.height) : nil
    }

    /// Most pictures a second first, then the smallest picture at least 640 wide: tracking a
    /// larger one takes longer and finds the hand no better.
    private static func bestFormat(of camera: AVCaptureDevice) -> AVCaptureDevice.Format? {
        func rate(_ format: AVCaptureDevice.Format) -> Double {
            format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
        }
        func width(_ format: AVCaptureDevice.Format) -> Int32 {
            CMVideoFormatDescriptionGetDimensions(format.formatDescription).width
        }
        return camera.formats.filter { width($0) >= 640 }.min { one, other in
            abs(rate(one) - rate(other)) > 0.5 ? rate(one) > rate(other) : width(one) < width(other)
        }
    }

    /// The rate always comes from the format in use: one it does not have stops the program.
    private static func apply(_ format: AVCaptureDevice.Format?, to camera: AVCaptureDevice, fastest: Bool) {
        guard (try? camera.lockForConfiguration()) != nil else { return }
        defer { camera.unlockForConfiguration() }
        if let format, camera.activeFormat != format { camera.activeFormat = format }
        guard fastest, let range = camera.activeFormat.videoSupportedFrameRateRanges
            .max(by: { $0.maxFrameRate < $1.maxFrameRate }) else { return }
        camera.activeVideoMinFrameDuration = range.minFrameDuration
        camera.activeVideoMaxFrameDuration = range.minFrameDuration
    }

    func captureOutput(_: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from _: AVCaptureConnection) {
        guard let onPicture, let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
        try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up).perform([request])
        let aspect = Double(CVPixelBufferGetWidth(pixels)) / Double(CVPixelBufferGetHeight(pixels))
        let hands = (request.results ?? []).compactMap { Self.hand($0, aspect: aspect) }
        onPicture(HandPicture(hands: hands, time: time, aspect: aspect))
    }

    private static func hand(_ found: VNHumanHandPoseObservation, aspect: Double) -> HandPicture.Seen? {
        let points = (try? found.recognizedPoints(.all)) ?? [:]
        let seen = points.filter { $0.value.confidence >= leastConfidence }.mapValues(\.location)
        let knuckles = knuckles.compactMap { seen[$0] }
        // All four: with one missing the middle of the palm would jump aside.
        guard let wrist = seen[.wrist], knuckles.count == Self.knuckles.count,
              let reading = HandReading(wrist: wrist, knuckles: knuckles,
                                        outerTips: outerTips.compactMap { seen[$0] },
                                        thumb: seen[.thumbTip], index: seen[.indexTip],
                                        middle: seen[.middleTip], aspect: aspect)
        else { return nil }
        return HandPicture.Seen(reading: reading, joints: seen.values.map { CGPoint(x: $0.x, y: 1 - $0.y) })
    }
}
