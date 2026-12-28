import CoreGraphics
import Foundation

enum VideoIssue: LocalizedError {
    case invalidTime, invalidFile, unsupported, exportFailed

    var errorDescription: String? {
        switch self {
        case .invalidTime: return "Check the in and out points. Keep at least one frame."
        case .invalidFile: return "The recording has no playable video."
        case .unsupported: return "This project uses unsupported settings. The original is unchanged."
        case .exportFailed: return "Unable to create an MP4. Check your destination and free space."
        }
    }
}

struct VideoPlan: Codable, Equatable {
    enum Aspect: String, Codable, CaseIterable {
        case original = "Original"
        case wide = "16:9"
        case square = "1:1"
        case tall = "9:16"

        func canvas(_ size: CGSize) -> CGSize {
            switch self {
            case .original:
                return CGSize(width: max(2, floor(size.width / 2) * 2), height: max(2, floor(size.height / 2) * 2))
            case .wide: return CGSize(width: 1920, height: 1080)
            case .square: return CGSize(width: 1080, height: 1080)
            case .tall: return CGSize(width: 1080, height: 1920)
            }
        }
    }

    var version = 1
    var start = 0.0
    var end: Double
    var removeMiddle = false
    var cutIn = 0.0
    var cutOut = 0.0
    var aspect = Aspect.original
    var padding = 0.0
    var radius = 0.0
    var dark = false
    var cropX = 0.0
    var cropY = 0.0
    var caption = ""
    var effectStart = 0.0
    var effectEnd: Double
    var zoom = 1.0
    var focusX = 0.5
    var focusY = 0.5

    init(duration: Double) {
        end = duration
        cutIn = duration / 3
        cutOut = duration * 2 / 3
        effectEnd = duration
    }

    func ranges(duration: Double) throws -> [Range<Double>] {
        guard version == 1, (0 ... 0.25).contains(padding), (0 ... 0.2).contains(radius),
              (0 ... 0.45).contains(cropX), (0 ... 0.45).contains(cropY), (1 ... 4).contains(zoom),
              (0 ... 1).contains(focusX), (0 ... 1).contains(focusY), caption.count <= 200
        else { throw VideoIssue.unsupported }
        guard duration.isFinite, duration > 0, start >= 0, end <= duration, end - start >= 1 / 30,
              effectStart >= 0, effectStart < effectEnd, effectEnd <= duration
        else { throw VideoIssue.invalidTime }
        if !removeMiddle { return [start ..< end] }
        guard cutIn - start >= 1 / 30, cutIn < cutOut, end - cutOut >= 1 / 30
        else { throw VideoIssue.invalidTime }
        return [start ..< cutIn, cutOut ..< end]
    }

    // Effects are attached to source time, including when a cut precedes them.
    func sourceTime(_ output: Double) -> Double {
        start + output + (removeMiddle && output >= cutIn - start ? cutOut - cutIn : 0)
    }

    func magnification(at time: Double) -> Double {
        let ramp = min(0.35, (effectEnd - effectStart) / 2)
        guard ramp > 0 else { return 1 }
        let fraction = max(0, min(1, min(time - effectStart, effectEnd - time) / ramp))
        return 1 + (zoom - 1) * fraction * fraction * (3 - 2 * fraction)
    }

    var outputDuration: Double {
        end - start - (removeMiddle ? cutOut - cutIn : 0)
    }

    // Invalid intermediate slider states must not replace the last playable revision.
    func save(to file: URL, duration: Double) throws {
        _ = try ranges(duration: duration)
        let kind = try EntryKind.read(file)
        guard kind == .missing || kind == .file else { throw CocoaError(.fileWriteNoPermission) }
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }

    static func read(_ file: URL, duration: Double) throws -> Self {
        let kind = try EntryKind.read(file)
        if kind == .missing { return Self(duration: duration) }
        guard kind == .file else { throw CocoaError(.fileReadNoPermission) }
        let plan = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
        _ = try plan.ranges(duration: duration)
        return plan
    }
}
