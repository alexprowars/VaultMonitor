import Foundation

enum TestProject {
    private final class Anchor {}
    static let root = Bundle(for: Anchor.self).resourceURL!.appending(path: "Fixtures")
}
