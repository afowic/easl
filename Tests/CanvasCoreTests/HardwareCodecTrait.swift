import Foundation
import Testing

extension Trait where Self == ConditionTrait {
    /// For every suite that encodes or decodes with VideoToolbox. Those have panicked macOS 27.4's kernel, so
    /// outside CI they run only when asked to. `scripts/check-codec-suites.sh` finds a suite without it.
    static var hardwareCodec: Self {
        let environment = ProcessInfo.processInfo.environment
        return .enabled(if: environment["CI"] == "true" || environment["EASL_HARDWARE_CODEC_TESTS"] == "1",
                        "VideoToolbox can panic this Mac's kernel. CI runs this; EASL_HARDWARE_CODEC_TESTS=1 does here.")
    }
}
