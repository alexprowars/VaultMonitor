import Foundation

enum Inspection: Identifiable {
    case guest(String)
    case service(ServiceRow), process(ProcessRow), container(ContainerRow)
    // Resolve the labels on display, so a selected record follows language changes.
    case details(String, String, recordID: String? = nil, status: (() -> StatusPresentation?)? = nil, () -> [(String, String)])

    var id: String {
        switch self {
        case .guest(let id): "vm-" + id
        case .service(let row): row.id
        case .process(let row): "pid-\(row.id)"
        case .container(let row): row.id
        case .details(let name, _, let id, _, _): id ?? name
        }
    }

    /// Keep a stable selection across filtering, reordering and polling.
    /// Titles can be shared by multiple records, or contain localized text.
    @MainActor static func record<Row: Identifiable>(
        _ item: Row, title: String, symbol: String, in feed: Feed<[Row]>,
        missing: @escaping () -> String = { tr("Unavailable") },
        fields: @escaping @MainActor (Row) -> [(String, String)]
    ) -> Self where Row.ID == String {
        let id = item.id
        return .details(title, symbol, recordID: id) { [weak feed] in
            if let error = feed?.error { return [(tr("Status"), error)] }
            guard let row = feed?.value?.first(where: { $0.id == id }) else {
                return [(tr("Status"), missing())]
            }
            return fields(row)
        }
    }
}
