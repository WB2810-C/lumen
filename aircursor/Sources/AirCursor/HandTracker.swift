import CoreGraphics
import HandCore
import Vision

/// The only file that knows Apple Vision. Swap this one to use another tracker.
final class HandTracker {
    private let request: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 2
        return r
    }()
    private static let minConfidence: Float = 0.3

    private static let joints: [(VNHumanHandPoseObservation.JointName, HandJoint)] = [
        (.wrist, .wrist),
        (.thumbCMC, .thumbCMC), (.thumbMP, .thumbMP), (.thumbIP, .thumbIP), (.thumbTip, .thumbTip),
        (.indexMCP, .indexMCP), (.indexPIP, .indexPIP), (.indexDIP, .indexDIP), (.indexTip, .indexTip),
        (.middleMCP, .middleMCP), (.middlePIP, .middlePIP), (.middleDIP, .middleDIP), (.middleTip, .middleTip),
        (.ringMCP, .ringMCP), (.ringPIP, .ringPIP), (.ringDIP, .ringDIP), (.ringTip, .ringTip),
        (.littleMCP, .littleMCP), (.littlePIP, .littlePIP), (.littleDIP, .littleDIP), (.littleTip, .littleTip),
    ]

    func hands(in buffer: CVPixelBuffer) throws -> [Hand] {
        let aspect = Double(CVPixelBufferGetWidth(buffer)) / Double(CVPixelBufferGetHeight(buffer))
        return try run(VNImageRequestHandler(cvPixelBuffer: buffer, options: [:]), aspect: aspect)
    }

    func hands(in image: CGImage) throws -> [Hand] {
        try run(VNImageRequestHandler(cgImage: image, options: [:]),
                aspect: Double(image.width) / Double(image.height))
    }

    private func run(_ handler: VNImageRequestHandler, aspect: Double) throws -> [Hand] {
        try handler.perform([request])
        return try (request.results ?? []).map { observation in
            let found = try observation.recognizedPoints(.all)
            var points: [HandJoint: Vec] = [:]
            for (name, joint) in Self.joints {
                guard let p = found[name], p.confidence >= Self.minConfidence else { continue }
                points[joint] = Hand.normalize(x: Double(p.location.x), y: Double(p.location.y), aspect: aspect)
            }
            let side: Side = switch observation.chirality {
            case .left: .left
            case .right: .right
            default: .unknown
            }
            return Hand(points: points, side: side)
        }
    }
}
