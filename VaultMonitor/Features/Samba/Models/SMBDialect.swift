import Foundation

enum SMBDialect {
    static let values = ["SMB2_02","SMB2_10","SMB3_00","SMB3_02","SMB3_11"]
    static func canonical(_ value: String) -> String {
        switch value { case "SMB3": "SMB3_11"; case "SMB2": "SMB2_10"; default: value }
    }
    static func valid(_ min: String, _ max: String) -> Bool {
        guard let low = values.firstIndex(of: min), let high = values.firstIndex(of: max) else { return false }
        return low <= high
    }
}
