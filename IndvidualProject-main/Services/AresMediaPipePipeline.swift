import Foundation
import AVFoundation

#if canImport(MediaPipeTasksVision)
import MediaPipeTasksVision

// MediaPipe Pose Landmarker is a separate local .task model. It is not
// contained inside AresExerciseClassifier.mlpackage.
nonisolated final class AresMediaPipePipeline {
    private let landmarker: PoseLandmarker
    private let classifier: AresExerciseInferenceService
    private var window: [[Float]] = []
    private var lastTimestamp: Int = -1
    private var lastPrediction: AresExercisePrediction?
    private var frameCount = 0
    private var invalidFrames = 0

    init() throws {
        guard let path = Bundle.main.path(forResource: "pose_landmarker_lite", ofType: "task") else {
            throw NSError(domain: "AresMediaPipe", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "pose_landmarker_lite.task is missing"])
        }
        let options = PoseLandmarkerOptions()
        options.baseOptions.modelAssetPath = path
        options.runningMode = .video
        options.numPoses = 1
        options.minPoseDetectionConfidence = 0.55
        options.minPosePresenceConfidence = 0.55
        options.minTrackingConfidence = 0.55
        landmarker = try PoseLandmarker(options: options)
        classifier = try AresExerciseInferenceService()
    }

    func reset() {
        window.removeAll(keepingCapacity: true)
        lastPrediction = nil
        lastTimestamp = -1
        frameCount = 0
        invalidFrames = 0
    }

    // Called on AVCaptureVideoDataOutput's serial queue. Never on main.
    /// `framesAreUpright`: the capture connection already rotates frames to
    /// portrait and mirrors them like the preview (set by CameraCoachEngine).
    /// Otherwise frames arrive in the sensor's landscape orientation.
    func process(_ sampleBuffer: CMSampleBuffer, framesAreUpright: Bool) -> AresExercisePrediction? {
        do {
            let seconds = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
            guard seconds.isFinite else { return nil }
            let timestamp = Int(seconds * 1000)
            guard timestamp > lastTimestamp else { return nil }
            lastTimestamp = timestamp
            // Either way MediaPipe sees the same upright, mirrored portrait
            // image the member sees in the preview.
            let image = try MPImage(sampleBuffer: sampleBuffer,
                                    orientation: framesAreUpright ? .up : .leftMirrored)
            let result = try landmarker.detect(videoFrame: image, timestampInMilliseconds: timestamp)
            guard let landmarks = result.landmarks.first, landmarks.count == 33 else {
                invalidFrames += 1
                if invalidFrames >= 3 {
                    window.removeAll(keepingCapacity: true)
                    lastPrediction = nil
                }
                return nil
            }
            let points = landmarks.map { point in
                AresPosePoint(x: Double(point.x), y: Double(point.y), z: Double(point.z),
                              visibility: point.visibility?.doubleValue ?? 1)
            }
            // A few briefly low-visibility joints (e.g. loose trousers)
            // shouldn't erase the whole 30-frame history. Still require
            // adequate coverage; never synthesize unknown model landmarks.
            let requiredVisibility = AresPoseFeatures.indices.map { points[$0].visibility }
            let averageVisibility = requiredVisibility.reduce(0, +) / Double(requiredVisibility.count)
            guard requiredVisibility.filter({ $0 >= 0.50 }).count >= 10,
                  requiredVisibility.allSatisfy({ $0 >= 0.30 }),
                  averageVisibility >= 0.60,
                  let features = AresPoseFeatures.extract(points) else {
                invalidFrames += 1
                if invalidFrames >= 3 {
                    window.removeAll(keepingCapacity: true)
                    lastPrediction = nil
                }
                return nil
            }
            invalidFrames = 0
            window.append(features)
            frameCount += 1
            if window.count > 30 { window.removeFirst() }
            guard window.count == 30 else { return nil }
            // Classify every fifth accepted frame to reduce Core ML work.
            if frameCount % 5 == 0 || lastPrediction == nil {
                lastPrediction = try classifier.predict(window: window)
            }
            return lastPrediction
        } catch {
            window.removeAll(keepingCapacity: true)
            lastPrediction = nil
            return nil
        }
    }
}
#endif
