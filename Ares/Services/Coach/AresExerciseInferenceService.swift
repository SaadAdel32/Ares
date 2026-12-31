import Foundation
import CoreML

// The exercise model was trained on MediaPipe IMAGE landmarks (not Apple Vision
// joints or MediaPipe world landmarks). Keep this feature order in sync with
// scripts/features.py in Ares_Offline_CoreML_Starter.
nonisolated struct AresPosePoint {
    let x: Double
    let y: Double
    let z: Double
    let visibility: Double
}

nonisolated enum AresPoseFeatures {
    static let indices = [11, 12, 13, 14, 15, 16, 23, 24, 25, 26, 27, 28]
    static let angleTriples = [(0, 2, 4), (1, 3, 5), (6, 8, 10), (7, 9, 11),
                               (0, 6, 8), (1, 7, 9), (6, 0, 2), (7, 1, 3)]
    static let distancePairs = [(0, 1), (6, 7), (6, 8), (7, 9), (0, 6), (1, 7),
                                (2, 8), (3, 9), (4, 0), (5, 1), (4, 6), (5, 7)]
    static let yPairs = [(2, 0), (3, 1)]
    static let normPairs = [(0, 6), (1, 7), (6, 8), (7, 9)]

    // Original upstream feature code treats ANY exact zero coordinate as
    // missing. That is imperfect but retained for numerical compatibility.
    private static func missing(_ points: AresPosePoint...) -> Bool {
        points.contains { $0.x == 0 || $0.y == 0 || $0.z == 0 }
    }
    private static func angle(_ a: AresPosePoint, _ b: AresPosePoint, _ c: AresPosePoint) -> Double {
        guard !missing(a, b, c) else { return -1 }
        let radians = atan2(c.y - b.y, c.x - b.x) - atan2(a.y - b.y, a.x - b.x)
        let degrees = abs(radians * 180 / .pi)
        return degrees > 180 ? 360 - degrees : degrees
    }
    private static func distance(_ a: AresPosePoint, _ b: AresPosePoint) -> Double {
        guard !missing(a, b) else { return -1 }
        return sqrt(pow(a.x-b.x, 2) + pow(a.y-b.y, 2) + pow(a.z-b.z, 2))
    }
    private static func yDistance(_ a: AresPosePoint, _ b: AresPosePoint) -> Double {
        guard !missing(a, b) else { return -1 }
        return abs(a.y-b.y)
    }

    static func extract(_ landmarks: [AresPosePoint]) -> [Float]? {
        guard landmarks.count == 33,
              landmarks.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { return nil }
        let p = indices.map { landmarks[$0] }
        var features = angleTriples.map { angle(p[$0.0], p[$0.1], p[$0.2]) }
        let normalization = normPairs.map { distance(p[$0.0], p[$0.1]) }.first(where: { $0 > 0 }) ?? 0.5
        for (a,b) in distancePairs {
            let d = distance(p[a], p[b]); features.append(d == -1 ? -1 : d / normalization)
        }
        for (a,b) in yPairs {
            let d = yDistance(p[a], p[b]); features.append(d == -1 ? -1 : d / normalization)
        }
        return features.count == 22 ? features.map(Float.init) : nil
    }
}

nonisolated struct AresExercisePrediction {
    let label: String
    let confidence: Float
    let timestamp: Date
}

nonisolated enum AresClassifierError: LocalizedError {
    case missingModel, missingPreprocessing, invalidPreprocessing, unexpectedOutput
    var errorDescription: String? {
        switch self {
        case .missingModel: return "Core ML model isn't bundled or compiled by Xcode"
        case .missingPreprocessing: return "preprocessing.json is missing — export it from your Mac"
        case .invalidPreprocessing: return "Preprocessing must have 660 means/scales and 4 labels"
        case .unexpectedOutput: return "Unexpected Core ML output shape"
        }
    }
}

private nonisolated struct AresPreprocessing: Decodable {
    let sequence_length: Int
    let features_per_frame: Int
    let mean: [Double]
    let scale: [Double]
    let labels: [String]
}

// Construct and call from the serial camera queue. Never deserialize the
// downloaded sklearn .pkl files inside an iOS app.
nonisolated final class AresExerciseInferenceService {
    private let model: MLModel
    private let pre: AresPreprocessing
    private let inputName: String
    private let outputName: String

    init() throws {
        guard let url = Bundle.main.url(forResource: "AresExerciseClassifier", withExtension: "mlmodelc") else {
            throw AresClassifierError.missingModel
        }
        guard let jsonURL = Bundle.main.url(forResource: "preprocessing", withExtension: "json") else {
            throw AresClassifierError.missingPreprocessing
        }
        let config = try JSONDecoder().decode(AresPreprocessing.self, from: Data(contentsOf: jsonURL))
        guard config.sequence_length == 30, config.features_per_frame == 22,
              config.mean.count == 660, config.scale.count == 660, config.labels.count == 4,
              config.mean.allSatisfy(\.isFinite),
              config.scale.allSatisfy({ $0.isFinite && $0 > 0 }) else {
            throw AresClassifierError.invalidPreprocessing
        }
        pre = config
        model = try MLModel(contentsOf: url)
        inputName = "input_layer_5"
        outputName = "Identity"
    }

    func predict(window: [[Float]]) throws -> AresExercisePrediction {
        guard window.count == 30, window.allSatisfy({ $0.count == 22 }) else {
            throw AresClassifierError.invalidPreprocessing
        }
        let array = try MLMultiArray(shape: [1, 30, 22], dataType: .float32)
        for frame in 0..<30 {
            for feature in 0..<22 {
                let index = frame * 22 + feature
                array[index] = NSNumber(value: (Double(window[frame][feature]) - pre.mean[index]) / pre.scale[index])
            }
        }
        let provider = try MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(multiArray: array)])
        let prediction = try model.prediction(from: provider)
        guard let result = prediction.featureValue(for: outputName)?.multiArrayValue,
              result.count == 4 else { throw AresClassifierError.unexpectedOutput }
        let scores = (0..<4).map { result[$0].floatValue }
        guard let best = scores.indices.max(by: { scores[$0] < scores[$1] }) else {
            throw AresClassifierError.unexpectedOutput
        }
        return AresExercisePrediction(label: pre.labels[best], confidence: scores[best], timestamp: Date())
    }
}
