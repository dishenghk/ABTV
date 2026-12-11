import CoreGraphics
import CoreImage
import XCTest
@testable import ABTV

final class LoginQRCodeTests: XCTestCase {
    private let loginURL = "https://passport.bilibili.com/h5-app/passport/login/scan?navhide=1&qrcode_key=0123456789abcdef0123456789abcdef&from=main_web"

    func testQRCodeDecodesToTheCompleteLoginURLAtTVDisplaySize() throws {
        let code = try XCTUnwrap(LoginQRCode.render(loginURL))
        let size = 390
        let context = try XCTUnwrap(CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        context.interpolationQuality = .none
        context.draw(code, in: CGRect(x: 0, y: 0, width: size, height: size))
        let screenImage = try XCTUnwrap(context.makeImage())
        let detector = try XCTUnwrap(CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: CIContext(options: [.useSoftwareRenderer: true]),
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        ))
        let codes = detector.features(in: CIImage(cgImage: screenImage)).compactMap {
            ($0 as? CIQRCodeFeature)?.messageString
        }
        XCTAssertEqual(codes, [loginURL])
    }

    func testQRCodeKeepsFourWhiteModulesAroundEveryEdge() throws {
        let code = try XCTUnwrap(LoginQRCode.render(loginURL))
        XCTAssertEqual(code.width, code.height)
        let width = code.width
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: code.height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        context.draw(code, in: CGRect(x: 0, y: 0, width: width, height: code.height))
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        for y in 0..<code.height {
            for x in 0..<width where x < 4 || y < 4 || x >= width - 4 || y >= code.height - 4 {
                guard pixels[y * width + x] == 255 else {
                    return XCTFail("二维码静区在 (\(x), \(y)) 出现非白色像素")
                }
            }
        }
    }
}
