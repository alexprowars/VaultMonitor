import Foundation

enum Inspection: Identifiable {
    case guest(String)
    case service(ServiceRow), process(ProcessRow), container(ContainerRow)
    // Resolve the labels on display, so a selected record follows language changes.
    case details(String, String, () -> [(String, String)])

    var id: String {
        switch self {
        case .guest(let id): "vm-" + id
        case .service(let row): row.id
        case .process(let row): "pid-\(row.id)"
        case .container(let row): row.id
        case .details(let name, _, _): name
        }
    }
}
