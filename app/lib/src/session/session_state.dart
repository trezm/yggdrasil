import 'package:ygg_core/model.dart';

import 'error_text.dart';

/// Where loading a review stands.
enum LoadPhase {
  /// Fetching and analysing (also while a previous analysis is shown).
  loading,

  /// The analysis is available.
  ready,

  /// The last load failed; a previous analysis may still be shown.
  failed,
}

/// Where submitting a review stands.
sealed class SubmitState {
  const SubmitState();
}

/// Nothing is being submitted.
final class SubmitIdle extends SubmitState {
  const SubmitIdle();
}

/// The review is being sent.
final class SubmitInProgress extends SubmitState {
  const SubmitInProgress();
}

/// The review was created on the code host.
final class SubmitSucceeded extends SubmitState {
  const SubmitSucceeded({required this.review, required this.commentCount});

  final SubmittedReview review;

  /// How many line comments were sent with it.
  final int commentCount;
}

/// The code host rejected the review or could not be reached. Drafts and the
/// body are kept.
final class SubmitFailed extends SubmitState {
  const SubmitFailed(this.error, {this.partial = false});
  final bool partial;

  final ErrorText error;
}
