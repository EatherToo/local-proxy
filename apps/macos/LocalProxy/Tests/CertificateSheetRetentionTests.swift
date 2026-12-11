import AppKit
import XCTest
@testable import LocalProxyKit

final class CertificateSheetRetentionTests: XCTestCase {
    @MainActor
    func testEnsureGeneratedUsesExportProviderAndLeavesFingerprint() async {
        let model = CertificateViewModel()
        model.exportProvider = {
            .success(CertExportResult(
                filename: "FlashProxy-root.crt",
                format: "pem",
                certificatePEM: "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n",
                fingerprintSHA256: "abc123"
            ))
        }
        model.statusProvider = {
            CertificateStatus(state: "untrusted", fingerprintSHA256: "abc123", subject: "Flash Proxy Local Root")
        }
        let outcome = await model.ensureGenerated()
        guard case .succeeded = outcome else {
            XCTFail("expected success, got \(outcome)")
            return
        }
        XCTAssertEqual(model.fingerprint, "abc123")
        XCTAssertEqual(model.state, .untrusted)
        XCTAssertEqual(model.operationPhase, "succeeded")
        XCTAssertNotNil(model.exportedPEM)
    }

    @MainActor
    func testEnsureGeneratedSurfacesProviderFailure() async {
        let model = CertificateViewModel()
        model.exportProvider = {
            .failure(ControlFailure(status: 500, code: "ca_error", message: "boom"))
        }
        let outcome = await model.ensureGenerated()
        guard case let .failed(code, _, _, _) = outcome else {
            XCTFail("expected failure")
            return
        }
        XCTAssertEqual(code, "ca_error")
        XCTAssertEqual(model.operationPhase, "failed")
        XCTAssertTrue(model.lastError?.contains("boom") == true || model.lastError == "ca_error")
    }
}
