import ActivityKit
import Foundation

struct EdithActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let status: String
    }
    let started: Date
}
