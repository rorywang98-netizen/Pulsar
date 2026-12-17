import Foundation

func verifyAccountCardSizeRegression(_ expect: (Bool, String) -> Void) {
    let normal = AccountCardSize(AccountCardSize.standard)
    let small = AccountCardSize(-1)
    let large = AccountCardSize(9)
    expect(normal.scale == 1 && normal.points(28) == 28, "Default preserves existing layout")
    expect(small.scale == 0.85 && large.scale == 1.35, "Clamp both slider endpoints")
    expect(AccountCardSize(.nan).scale == 1 && AccountCardSize(.infinity).scale == 1, "Invalid scales fall back")
    expect(AccountCardSize(1.073).scale == 1.073, "Preserve intermediate slider values")
    expect(small.font(10) >= 9.5 && small.font(14) < 14 && large.font(14) > 14, "Bound small print and scale titles")
    expect(small.points(4) < normal.points(4) && normal.points(4) < large.points(4), "Meters resize with the card")
    for width: CGFloat in [320, 340] {
        expect(large.stackPlan(width: width), "Preserve space for names on narrow cards")
        for highlighted in [true, false] {
            expect(large.columns(width: width, highlighted: highlighted) == 1, "Large readings reflow on narrow cards")
            expect(small.columns(width: width, highlighted: highlighted) == 2, "Small readings can share a row")
        }
    }
    expect(!small.stackPlan(width: 340), "Compact cards can show the plan beside the name")
    expect(!normal.stackPlan(width: 340) && normal.columns(width: 320, highlighted: true) == 2,
           "Standard cards preserve the compact paired layout")
    expect(normal.columns(width: 390, highlighted: true) == 2 && !normal.stackPlan(width: 390), "Default width retains the paired layout")
    expect(large.columns(width: 520, highlighted: true) == 2, "Wide cards can pair large readings")
}
