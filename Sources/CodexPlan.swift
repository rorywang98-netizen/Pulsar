import Foundation

/// Codex CLI tier labels for presentation. Keep the original plan name in
/// snapshots and the registry: the shared PlanKind also classifies "promax"
/// and several unrelated plans as .max.
enum CodexPlan {
    static func displayName(_ plan: PlanInfo) -> String {
        let name = plan.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name.lowercased() {
        case "prolite", "pro_lite", "pro-lite", "pro lite", "pro100", "pro 100":
            return "Pro 100"
        case "pro", "pro200", "pro 200":
            return "Pro 200"
        case "promax", "pro_max", "pro-max", "pro max", "pro500", "pro 500":
            return "Pro 500"
        case "free", "plus", "team", "business", "enterprise":
            return name.capitalized
        default:
            return name
        }
    }
}
