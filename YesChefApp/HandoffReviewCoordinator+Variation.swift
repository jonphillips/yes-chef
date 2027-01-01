import YesChefCore

extension HandoffReviewCoordinator {
  func saveScopedVariationButtonTapped(_ review: RecipeAdjustmentReviewState) -> Result<Void, any Error> {
    guard let opened = review.openedVariation else {
      return .failure(HandoffReviewError.invalidVariationReview)
    }
    do {
      let derivation = try commitReviewWrite(recordWhen: { $0.isRepresentable }) { db in
        let derivation = try RecipeRepository.saveEditedVariation(
          opened: opened,
          resolvedDetail: review.proposedDetail,
          note: review.proposal.methodNote,
          in: db,
          now: now
        )
        guard derivation.isRepresentable else { return derivation }
        return derivation
      }
      guard derivation.isRepresentable else {
        return .failure(HandoffReviewError.variationCannotRepresent)
      }
      adjustmentReview = nil
      return .success(())
    } catch {
      return .failure(error)
    }
  }
}
