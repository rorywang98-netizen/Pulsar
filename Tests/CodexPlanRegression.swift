import Foundation

func runCodexPlanRegressionTests(_ expect: (Bool, String) -> Void) {
    for (raw, label) in [
        ("pro", "Pro 200"), ("promax", "Pro 500"), ("prolite", "Pro 100"),
        ("Pro_Max", "Pro 500"), ("Pro Lite", "Pro 100"), ("PRO 500", "Pro 500"),
        ("plus", "Plus"), ("max", "max"), ("sci_promax", "sci_promax"),
        ("self_serve_business_prolite", "self_serve_business_prolite"),
        ("pro_future", "pro_future")
    ] {
        let usage = CodexProvider.parseWhamUsageJSON(["plan_type": raw])
        expect(usage.plan.map(CodexPlan.displayName) == label, "Codex quota label for \(raw)")
        let identity = Formatters.extractCodexAuthIdentity(from: [
            "tokens": ["account_id": "synthetic-account"],
            "profile": ["https://api.openai.com/auth": ["chatgpt_user_id": "synthetic-user", "chatgpt_plan_type": raw]]
        ])
        expect(identity?.plan == usage.plan, "Codex auth and quota agree for \(raw)")
    }

    let cached = PlanInfo(kind: .max, displayName: "promax")
    let missing = CodexProvider.parseWhamUsageJSON([:], fallbackPlan: cached)
    expect(missing.plan == cached, "Codex fallback retains the cached raw promax plan")
    expect(missing.plan.map(CodexPlan.displayName) == "Pro 500", "Legacy max/promax registry renders Pro 500")
    let latest = CodexProvider.parseWhamUsageJSON(["plan_type": "pro"], fallbackPlan: cached)
    expect(latest.plan?.displayName == "pro", "A new Codex quota plan keeps its source ID")
    expect(latest.plan.map(CodexPlan.displayName) == "Pro 200", "Quota changes supersede cached Pro 500")
    expect(CodexPlan.displayName(PlanInfo(kind: .max)) == "Max", "Generic Max alone does not identify Pro 500")
}
