import CoreText
import Foundation
import os

/// Registers the bundled fonts at launch, so no Info.plist entry is needed.
enum FontRegistry {
    private static let log = Logger(subsystem: "com.lensdm.app", category: "fonts")

    static func registerBundledFonts() {
        let urls = (Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [])
            + (Bundle.main.urls(forResourcesWithExtension: "otf", subdirectory: nil) ?? [])
        for url in urls {
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                let message = error?.takeRetainedValue().localizedDescription ?? "unknown error"
                log.error("Could not register \(url.lastPathComponent, privacy: .public): \(message, privacy: .public)")
            }
        }
    }
}
