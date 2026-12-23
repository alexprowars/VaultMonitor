import Foundation

/// A validation attempt has its own identity so the same error can be revealed again.
struct FormIssue<Target: Hashable & Sendable>: LocalizedError, Identifiable {
    let id: UUID
    let target: Target
    let message: String
    var errorDescription: String? { message }

    init(_ target: Target, _ message: String, id: UUID = UUID()) {
        self.id = id
        self.target = target
        self.message = message
    }

    /// Only a new submission should move focus. Revalidation can update the
    /// explanation for the same input without interrupting typing.
    func rechecked(_ validate: () throws -> Void) -> Self? {
        do { try validate() }
        catch let next as Self where next.target == target {
            return Self(target, next.message, id: id)
        } catch { return nil }
        return nil
    }

    static func check<T>(_ target: Target, _ validate: () throws -> T) throws -> T {
        do { return try validate() }
        catch { throw Self(target, error.localizedDescription) }
    }
}
