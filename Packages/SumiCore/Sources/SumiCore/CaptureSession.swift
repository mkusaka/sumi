import CoreGraphics
import Foundation

/// Transitions are synchronous. Acquire the next state before suspending for OS work.
public struct CaptureSession<Recording> {
    public enum Phase: Equatable, Sendable {
        case recovering, idle, capturing, starting, recording, finalizing
    }

    private enum State {
        case recovering, idle, capturing, starting, recording(Recording, Date), finalizing
    }
    private var state: State = .recovering
    public init() {}

    public var phase: Phase {
        switch state {
        case .recovering: .recovering
        case .idle: .idle
        case .capturing: .capturing
        case .starting: .starting
        case .recording: .recording
        case .finalizing: .finalizing
        }
    }

    public var started: Date? {
        guard case let .recording(_, date) = state else { return nil }
        return date
    }

    public mutating func begin(video: Bool) -> Bool {
        guard case .idle = state else { return false }
        state = video ? .starting : .capturing
        return true
    }

    public mutating func didStart(_ recording: Recording, at date: Date = Date()) {
        guard case .starting = state else { return }
        state = .recording(recording, date)
    }

    public mutating func requestStop() -> Recording? {
        guard case let .recording(recording, _) = state else { return nil }
        state = .finalizing
        return recording
    }

    public mutating func finish() { state = .idle }
}

public enum PreviewCorner: String, CaseIterable, Sendable {
    case bottomLeft, bottomRight, topLeft, topRight

    public func origin(in frame: CGRect, size: CGSize, index: Int) -> CGPoint {
        let inset: CGFloat = 16
        let offset = inset + CGFloat(index) * (size.height + 10)
        let left = self == .bottomLeft || self == .topLeft
        let bottom = self == .bottomLeft || self == .bottomRight
        let x = left ? frame.minX + inset : frame.maxX - size.width - inset
        let y = bottom ? frame.minY + offset : frame.maxY - size.height - offset
        return CGPoint(x: max(frame.minX, min(x, frame.maxX - size.width)),
                       y: max(frame.minY, min(y, frame.maxY - size.height)))
    }
}
