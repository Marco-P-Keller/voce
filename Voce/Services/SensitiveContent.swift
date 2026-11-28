import Foundation
import SensitiveContentAnalysis

/// Uses Apple's on-device Sensitive Content Analysis. When the person (or a parent through
/// Screen Time) has turned on Sensitive Content Warnings, nude images are blurred until tapped.
enum SensitiveContent {
    static var isActive: Bool {
        SCSensitivityAnalyzer().analysisPolicy != .disabled
    }

    static func isSensitive(_ url: URL) async -> Bool {
        let analyzer = SCSensitivityAnalyzer()
        guard analyzer.analysisPolicy != .disabled else { return false }
        return (try? await analyzer.analyzeImage(at: url).isSensitive) ?? false
    }
}
