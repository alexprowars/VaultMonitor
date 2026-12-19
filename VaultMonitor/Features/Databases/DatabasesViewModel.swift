import Foundation
import Observation

@MainActor @Observable
final class DatabasesViewModel {
    var engine = 0
    let mysql = SQLViewModel(postgres: false)
    let postgres = SQLViewModel(postgres: true)
    let redis = RedisViewModel()

    var sql: SQLViewModel { engine == 1 ? postgres : mysql }
}
