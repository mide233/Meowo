#include "fsrs.h"

#include <algorithm>
#include <array>
#include <cmath>

namespace meowo {

namespace {

// Canonical FSRS-5 default parameter weights (19 parameters).
constexpr std::array<double, 19> kW = {
    0.40255, 1.18385, 3.173,   15.69105, 7.1949,  0.5345,  1.4604,
    0.0046,  1.54575, 0.1192,  1.01925,  1.9395,  0.11,    0.29605,
    2.2698,  0.2315,  2.9898,  0.51655,  0.6621,
};

constexpr double kFactor = 19.0 / 81.0;
constexpr double kDecay = -0.5;
constexpr double kMinStability = 0.1;
constexpr double kMaxStability = 36500.0;
constexpr int64_t kMaxIntervalDays = 3650;
constexpr int64_t kMsPerMinute = 60LL * 1000LL;
constexpr int64_t kMsPerDay = 86400LL * 1000LL;

double clamp_difficulty(double d) {
  if (!std::isfinite(d)) return 5.0;
  return std::clamp(d, 1.0, 10.0);
}

double clamp_stability(double s) {
  if (!std::isfinite(s)) return kMinStability;
  return std::clamp(s, kMinStability, kMaxStability);
}

double initial_stability(int rating) {
  const int idx = std::clamp(rating, 1, 4) - 1;
  return clamp_stability(kW[static_cast<size_t>(idx)]);
}

double initial_difficulty(int rating) {
  const int g = std::clamp(rating, 1, 4);
  return clamp_difficulty(kW[4] - std::exp(kW[5] * (g - 1)) + 1.0);
}

double next_difficulty(double d, int rating) {
  const double delta = -kW[6] * (rating - 3);
  const double damped = d + delta * ((10.0 - d) / 9.0);
  const double target = initial_difficulty(4);
  return clamp_difficulty(kW[7] * target + (1.0 - kW[7]) * damped);
}

double short_term_stability(double s, int rating) {
  return clamp_stability(s * std::exp(kW[17] * (rating - 3 + kW[18])));
}

double recall_stability(double d, double s, double r, int rating) {
  const double hard_penalty = (rating == 2) ? kW[15] : 1.0;
  const double easy_bonus = (rating == 4) ? kW[16] : 1.0;
  const double growth = std::exp(kW[8]) * (11.0 - d) * std::pow(s, -kW[9]) *
                        (std::exp(kW[10] * (1.0 - r)) - 1.0) * hard_penalty *
                        easy_bonus;
  return clamp_stability(s * (growth + 1.0));
}

double forget_stability(double d, double s, double r) {
  const double next_s = kW[11] * std::pow(d, -kW[12]) *
                        (std::pow(s + 1.0, kW[13]) - 1.0) *
                        std::exp(kW[14] * (1.0 - r));
  return clamp_stability(std::min(s, next_s));
}

}  // namespace

double fsrs_retrievability(double elapsed_days, double stability) {
  if (!std::isfinite(stability) || stability <= 0.0) return 1.0;
  const double t =
      (std::isfinite(elapsed_days) && elapsed_days > 0.0) ? elapsed_days : 0.0;
  const double r = std::pow(1.0 + kFactor * (t / stability), kDecay);
  return std::clamp(r, 0.0, 1.0);
}

int64_t fsrs_next_interval(double stability, double desired_retention) {
  const double s = clamp_stability(stability);
  const double r =
      std::isfinite(desired_retention)
          ? std::clamp(desired_retention, 0.80, 0.95)
          : 0.90;
  const double raw = (s / kFactor) * (std::pow(r, 1.0 / kDecay) - 1.0);
  if (!std::isfinite(raw) || raw < 1.0) return 1;
  return std::clamp<int64_t>(static_cast<int64_t>(std::llround(raw)), 1,
                             kMaxIntervalDays);
}

FsrsCardState fsrs_bootstrap_from_sm2(double ease, int64_t interval_days,
                                      int64_t repetitions) {
  FsrsCardState out;
  out.repetitions = std::clamp<int64_t>(repetitions, 0, 1000000);
  out.interval_days = std::clamp<int64_t>(interval_days, 0, kMaxIntervalDays);
  if (out.repetitions <= 0) {
    out.state = 0;
    out.stability = 0.0;
    out.difficulty = 0.0;
    return out;
  }
  const double clean_ease =
      std::isfinite(ease) ? std::clamp(ease, 1.3, 3.5) : 2.5;
  out.stability =
      clamp_stability(std::max(0.5, static_cast<double>(out.interval_days)));
  out.difficulty =
      clamp_difficulty(10.0 - ((clean_ease - 1.3) / 2.2) * 7.0);
  out.state = 2;  // Review
  return out;
}

FsrsStepResult fsrs_schedule_review(const FsrsCardState& current, int rating,
                                    double elapsed_days,
                                    double desired_retention, int64_t now_ms) {
  const int g = std::clamp(rating, 1, 4);
  const double ret_target =
      std::isfinite(desired_retention)
          ? std::clamp(desired_retention, 0.80, 0.95)
          : 0.90;
  const double elapsed =
      (std::isfinite(elapsed_days) && elapsed_days > 0.0) ? elapsed_days : 0.0;

  FsrsStepResult result;
  FsrsCardState next = current;

  if (current.state == 0 || current.stability <= 0.0 ||
      current.difficulty <= 0.0) {
    // First-ever FSRS review for a New card.
    next.stability = initial_stability(g);
    next.difficulty = initial_difficulty(g);
    result.retrievability_before = 1.0;
    if (g == 1) {
      next.state = 1;  // Learning
      next.repetitions = 0;
      next.interval_days = 0;
      result.next_due_ms = now_ms + 10 * kMsPerMinute;
    } else {
      next.state = 2;  // Review
      next.repetitions = 1;
      next.interval_days = fsrs_next_interval(next.stability, ret_target);
      result.next_due_ms = now_ms + next.interval_days * kMsPerDay;
    }
    result.next = next;
    return result;
  }

  const double r_now = fsrs_retrievability(elapsed, current.stability);
  result.retrievability_before = r_now;
  next.difficulty = next_difficulty(current.difficulty, g);

  if (elapsed < 1.0) {
    next.stability = short_term_stability(current.stability, g);
  } else if (g == 1) {
    next.stability = forget_stability(next.difficulty, current.stability, r_now);
  } else {
    next.stability =
        recall_stability(next.difficulty, current.stability, r_now, g);
  }

  if (g == 1) {
    next.state = 3;  // Relearning
    next.repetitions = 0;
    next.interval_days = 0;
    result.next_due_ms = now_ms + 10 * kMsPerMinute;
  } else {
    next.state = 2;  // Review
    next.repetitions = std::min<int64_t>(current.repetitions + 1, 1000000);
    next.interval_days = fsrs_next_interval(next.stability, ret_target);
    result.next_due_ms = now_ms + next.interval_days * kMsPerDay;
  }

  result.next = next;
  return result;
}

}  // namespace meowo
