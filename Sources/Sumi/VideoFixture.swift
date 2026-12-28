#if DEBUG
import AVFoundation
import CoreGraphics
import CoreImage

enum VideoFixture {
    // Test mode uses solid colors. Demo mode adds a white tracking mark for zoom checks.
    static func syntheticMovie(at url: URL, demo: Bool = false) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 160,
            AVVideoHeightKey: 90
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 160,
            kCVPixelBufferHeightKey as String: 90
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input, sourcePixelBufferAttributes: attributes
        )
        guard writer.canAdd(input) else { throw VideoIssue.exportFailed }
        writer.add(input)
        guard writer.startWriting() else { throw VideoIssue.exportFailed }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw VideoIssue.exportFailed }
        let context = CIContext(options: [.useSoftwareRenderer: true])
        let colors = [CIColor.red, CIColor.green, CIColor.blue]
        let bounds = CGRect(x: 0, y: 0, width: 160, height: 90)
        let seconds = demo ? 30 : 3
        let marker = CIImage(color: .white).cropped(to: CGRect(x: 96, y: 36, width: 12, height: 18))
        let timeout = ContinuousClock.now.advanced(by: .seconds(demo ? 90 : 20))
        for index in 0 ..< seconds * 30 {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, ContinuousClock.now < timeout else {
                    throw VideoIssue.exportFailed
                }
                try await Task.sleep(for: .milliseconds(5))
            }
            var buffer: CVPixelBuffer?
            let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard status == kCVReturnSuccess, let pixels = buffer else { throw VideoIssue.exportFailed }
            let second = index / 30
            let channel = demo ? (second < 10 ? 0 : second < 16 ? 1 : 2) : second
            let background = CIImage(color: colors[channel]).cropped(to: bounds)
            context.render(demo ? marker.composited(over: background) : background, to: pixels)
            let time = CMTime(value: CMTimeValue(index), timescale: 30)
            guard adaptor.append(pixels, withPresentationTime: time) else { throw VideoIssue.exportFailed }
        }
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds), timescale: 1))
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw VideoIssue.exportFailed }
    }
}
#endif
