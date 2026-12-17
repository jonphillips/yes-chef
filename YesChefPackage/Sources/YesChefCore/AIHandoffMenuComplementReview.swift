import Foundation

public struct AIHandoffMenuComplementReview: Equatable, Sendable {
  public let handoffID: AIHandoff.ID
  public let menuID: Menu.ID
  public let plan: MenuComplementPlan
  public let unparsedBlocks: [String]
  public let warnings: [String]

  public init(
    handoffID: AIHandoff.ID,
    menuID: Menu.ID,
    plan: MenuComplementPlan,
    unparsedBlocks: [String],
    warnings: [String] = []
  ) {
    self.handoffID = handoffID
    self.menuID = menuID
    self.plan = plan
    self.unparsedBlocks = unparsedBlocks
    self.warnings = warnings
  }
}

