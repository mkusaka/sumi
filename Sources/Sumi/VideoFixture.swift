#if DEBUG
import AVFoundation
import CoreImage

enum VideoFixture {
    // Each second is a distinct solid color so that cuts can be verified by decoding the result.
    static func syntheticMovie(at url: URL) async throws {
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
        let timeout = ContinuousClock.now.advanced(by: .seconds(20))
        for index in 0 ..< 90 {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, ContinuousClock.now < timeout else {
                    throw VideoIssue.exportFailed
                }
                try await Task.sleep(for: .milliseconds(5))
            }
            var buffer: CVPixelBuffer?
            let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard status == kCVReturnSuccess, let pixels = buffer else { throw VideoIssue.exportFailed }
            context.render(CIImage(color: colors[index / 30]).cropped(to: bounds), to: pixels)
            let time = CMTime(value: CMTimeValue(index), timescale: 30)
            guard adaptor.append(pixels, withPresentationTime: time) else { throw VideoIssue.exportFailed }
        }
        writer.endSession(atSourceTime: CMTime(value: 3, timescale: 1))
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw VideoIssue.exportFailed }
    }
}
#endif
