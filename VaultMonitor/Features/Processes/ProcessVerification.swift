import Foundation

extension ProcessRow {
    func verified(in output: String) throws -> Self {
        guard let current = Self.parse(output).first, current.id == id, current.name == name, current.user == user else {
            throw Failure(tr("The process has changed or exited. Refresh the list."))
        }
        return current
    }
}
