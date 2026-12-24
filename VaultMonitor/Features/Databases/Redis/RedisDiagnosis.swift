import Foundation

extension DatabaseDiagnosis {
    static func redis(_ message: String, inspect: @Sendable (String) async throws -> String) async -> Self {
        if message.contains("redis-cli: not found") || message.contains("redis-cli: command not found") {
            return Self(status: .init(tr("Redis client missing"), .warning),
                        detail: tr("Install redis-tools on the SSH server."))
        }
        if message.contains("NOPERM") || message.contains("NOAUTH") || message.contains("WRONGPASS") ||
            message.contains("AUTH failed") {
            return Self(status: .init(tr("Redis access denied"), .denied),
                        detail: tr("Check the SSH user’s redis-cli authentication and Redis ACL permissions."))
        }
        if message.contains("LOADING Redis") {
            return Self(status: .init(tr("Redis is loading data"), .pending),
                        detail: tr("The status will update automatically."))
        }
        if message.contains("DB index is out of range") {
            return Self(status: .init(tr("Redis database unavailable"), .warning),
                        detail: tr("Choose a database number configured on this Redis server."))
        }
        if message == "Could not connect to Redis at 127.0.0.1:6379: Connection refused" {
            return await DatabaseService.diagnose(.redis, endpoint: "127.0.0.1:6379", inspect: inspect)
        }
        return Self(status: .init(tr("Redis is unavailable"), .warning),
                    detail: tr("Check that redis-cli can connect to 127.0.0.1 on port 6379 and run SCAN."))
    }
}
