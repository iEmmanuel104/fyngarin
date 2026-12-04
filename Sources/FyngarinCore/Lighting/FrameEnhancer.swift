import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import Foundation

/// Samples luma from a camera frame on a coarse grid (cheap: ~2k reads per frame).
public enum LumaSampler {
    public static func sample(_ buffer: CVPixelBuffer, gridWidth: Int = 64, gridHeight: Int = 36) -> LumaStats {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        let format = CVPixelBufferGetPixelFormatType(buffer)
        var samples = [UInt8](repeating: 0, count: gridWidth * gridHeight)
        let isBiPlanar =
            format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            || format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

        if isBiPlanar, let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) {
            let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
            let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
            let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            let ptr = base.assumingMemoryBound(to: UInt8.self)
            for gy in 0..<gridHeight {
                let y = min(height - 1, (gy * height + height / 2) / gridHeight)
                for gx in 0..<gridWidth {
                    let x = min(width - 1, (gx * width + width / 2) / gridWidth)
                    samples[gy * gridWidth + gx] = ptr[y * stride + x]
                }
            }
        } else if format == kCVPixelFormatType_32BGRA, let base = CVPixelBufferGetBaseAddress(buffer) {
            let width = CVPixelBufferGetWidth(buffer)
            let height = CVPixelBufferGetHeight(buffer)
            let stride = CVPixelBufferGetBytesPerRow(buffer)
            let ptr = base.assumingMemoryBound(to: UInt8.self)
            for gy in 0..<gridHeight {
                let y = min(height - 1, (gy * height + height / 2) / gridHeight)
                for gx in 0..<gridWidth {
                    let x = min(width - 1, (gx * width + width / 2) / gridWidth)
                    let o = y * stride + x * 4
                    let b = Double(ptr[o]), g = Double(ptr[o + 1]), r = Double(ptr[o + 2])
                    samples[gy * gridWidth + gx] = UInt8(min(255, 0.299 * r + 0.587 * g + 0.114 * b))
                }
            }
        }
        return LumaStats.compute(samples: samples, width: gridWidth, height: gridHeight)
    }
}

/// Brightens / rebalances frames before hand tracking, only when lighting is poor.
public final class FrameEnhancer {
    private let context: CIContext
    private var pool: CVPixelBufferPool?
    private var poolWidth = 0
    private var poolHeight = 0

    public init() {
        context = CIContext(options: [.cacheIntermediates: false, .priorityRequestLow: false])
    }

    /// Returns an enhanced BGRA copy, or nil when the state needs no enhancement.
    public func enhance(_ buffer: CVPixelBuffer, for state: LightingState) -> CVPixelBuffer? {
        guard let filtered = filteredImage(CIImage(cvPixelBuffer: buffer), for: state) else { return nil }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard let output = makeBuffer(width: width, height: height) else { return nil }
        context.render(filtered, to: output)
        return output
    }

    func filteredImage(_ input: CIImage, for state: LightingState) -> CIImage? {
        var image = input
        switch state {
        case .normal, .bright:
            return nil
        case .dim:
            image = exposure(image, ev: 0.7)
            image = gamma(image, power: 0.85)
        case .dark:
            image = exposure(image, ev: 1.6)
            image = gamma(image, power: 0.7)
            let nr = CIFilter.noiseReduction()
            nr.inputImage = image
            nr.noiseLevel = 0.03
            nr.sharpness = 0.5
            image = nr.outputImage ?? image
        case .backlit:
            let hs = CIFilter.highlightShadowAdjust()
            hs.inputImage = image
            hs.shadowAmount = 0.9
            hs.highlightAmount = 0.6
            image = hs.outputImage ?? image
            image = exposure(image, ev: 0.4)
        }
        return image.cropped(to: input.extent)
    }

    private func exposure(_ image: CIImage, ev: Float) -> CIImage {
        let f = CIFilter.exposureAdjust()
        f.inputImage = image
        f.ev = ev
        return f.outputImage ?? image
    }

    private func gamma(_ image: CIImage, power: Float) -> CIImage {
        let f = CIFilter.gammaAdjust()
        f.inputImage = image
        f.power = power
        return f.outputImage ?? image
    }

    private func makeBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        if pool == nil || width != poolWidth || height != poolHeight {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ]
            var newPool: CVPixelBufferPool?
            CVPixelBufferPoolCreate(
                nil, [kCVPixelBufferPoolMinimumBufferCountKey as String: 3] as CFDictionary, attributes as CFDictionary, &newPool)
            pool = newPool
            poolWidth = width
            poolHeight = height
        }
        guard let pool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        return out
    }
}
