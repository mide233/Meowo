#pragma once

#include <cstdint>

namespace meowo {

// FSRS-5 memory state persisted per flashcard.
// State encoding matches Anki's FSRS state enum:
//   0 = New, 1 = Learning, 2 = Review, 3 = Relearning
struct FsrsCardState {
  double stability = 0.0;
  double difficulty = 0.0;
  int state = 0;
  int64_t interval_days = 0;
  int64_t repetitions = 0;
};

struct FsrsStepResult {
  FsrsCardState next;
  int64_t next_due_ms = 0;
  double retrievability_before = 1.0;
};

// Power-law forgetting curve: R(t, S) = (1 + (19/81) * (t / S))^-0.5
// Satisfies R(S, S) == 0.90 exactly.
double fsrs_retrievability(double elapsed_days, double stability);

// Computes optimal review interval in days [1, 3650] for a given stability and
// desired retention target in [0.80, 0.95].
int64_t fsrs_next_interval(double stability, double desired_retention);

// Bootstraps an FSRS-5 state losslessly from legacy SM-2 scheduling fields when
// stability <= 0 and repetitions > 0.
FsrsCardState fsrs_bootstrap_from_sm2(double ease, int64_t interval_days,
                                      int64_t repetitions);

// Advances an FSRS-5 card state by one review rating:
//   1 = Again, 2 = Hard, 3 = Good, 4 = Easy.
FsrsStepResult fsrs_schedule_review(const FsrsCardState& current, int rating,
                                    double elapsed_days,
                                    double desired_retention, int64_t now_ms);

}  // namespace meowo
