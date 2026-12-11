import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

enum LoginQRCode {
    private static let softwareContext = CIContext(options: [.useSoftwareRenderer: true])
    private static let defaultContext = CIContext()

    static func render(_ payload: String) -> CGImage? {
        guard !payload.isEmpty else { return nil }
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(payload.utf8)
        generator.correctionLevel = "M"
        guard let code = generator.outputImage else { return nil }
        let bounds = code.extent.insetBy(dx: -4, dy: -4)
        let white = CIImage(color: .white).cropped(to: bounds)
        let image = code.composited(over: white)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        return softwareContext.createCGImage(image, from: bounds, format: .RGBA8, colorSpace: colorSpace, deferred: false)
            ?? defaultContext.createCGImage(image, from: bounds, format: .RGBA8, colorSpace: colorSpace, deferred: false)
    }
}
