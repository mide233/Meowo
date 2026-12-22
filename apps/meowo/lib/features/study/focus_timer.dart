import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../ui/tokens.dart';

/// Global Focus / Pomodoro study timer owned by [WorkspaceController] so it
/// keeps ticking seamlessly across Library, Reader, Notes, Memos, and Flashcards.
class FocusTimerController extends ChangeNotifier {
  FocusTimerController({DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  static const List<int> presetsMinutes = [25, 50, 5];

  final DateTime Function() _clock;
  Timer? _ticker;
  DateTime? _endTime;
  int _totalSeconds = 25 * 60;
  int _remainingSeconds = 25 * 60;
  bool _running = false;
  bool _completed = false;
  bool _disposed = false;
  VoidCallback? onCompleted;
  final List<VoidCallback> _completedListeners = <VoidCallback>[];

  void addCompletedListener(VoidCallback listener) {
    if (_disposed || _completedListeners.contains(listener)) return;
    _completedListeners.add(listener);
  }

  void removeCompletedListener(VoidCallback listener) {
    _completedListeners.remove(listener);
  }

  int get totalSeconds => _totalSeconds;
  int get remainingSeconds => _remainingSeconds;
  bool get running => _running;
  bool get completed => _completed;
  bool get isActive =>
      _running || (!_completed && _remainingSeconds < _totalSeconds);

  double get progress => _totalSeconds > 0
      ? ((_totalSeconds - _remainingSeconds) / _totalSeconds).clamp(0.0, 1.0)
      : 0.0;

  String get formattedTime {
    final mins = (_remainingSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (_remainingSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  void selectPresetMinutes(int minutes) {
    if (_disposed) return;
    final clamped = minutes.clamp(1, 180);
    _ticker?.cancel();
    _ticker = null;
    _endTime = null;
    _running = false;
    _completed = false;
    _totalSeconds = clamped * 60;
    _remainingSeconds = _totalSeconds;
    notifyListeners();
  }

  /// Resynchronizes remaining time against wall-clock [_endTime] so Android
  /// Doze or OS suspend never causes countdown drift.
  void syncFromClock() {
    if (_disposed || !_running || _endTime == null) return;
    final leftMs = _endTime!.difference(_clock()).inMilliseconds;
    final nextSec = leftMs <= 0
        ? 0
        : (leftMs / 1000.0).ceil().clamp(0, _totalSeconds);
    if (nextSec <= 0) {
      _remainingSeconds = 0;
      _running = false;
      _completed = true;
      _endTime = null;
      _ticker?.cancel();
      _ticker = null;
      unawaited(HapticFeedback.heavyImpact());
      onCompleted?.call();
      for (final listener in List<VoidCallback>.of(_completedListeners)) {
        listener();
      }
      notifyListeners();
    } else if (nextSec != _remainingSeconds) {
      _remainingSeconds = nextSec;
      notifyListeners();
    }
  }

  void start() {
    if (_disposed || _running) return;
    if (_remainingSeconds <= 0 || _completed) {
      _remainingSeconds = _totalSeconds;
    }
    _completed = false;
    _running = true;
    _endTime = _clock().add(Duration(seconds: _remainingSeconds));
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 500), (_) {
      syncFromClock();
    });
    notifyListeners();
  }

  void pause() {
    if (_disposed || !_running) return;
    syncFromClock();
    if (!_running) return;
    _ticker?.cancel();
    _ticker = null;
    _endTime = null;
    _running = false;
    notifyListeners();
  }

  void toggle() => _running ? pause() : start();

  void reset() {
    if (_disposed) return;
    _ticker?.cancel();
    _ticker = null;
    _endTime = null;
    _running = false;
    _completed = false;
    _remainingSeconds = _totalSeconds;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    _ticker = null;
    _completedListeners.clear();
    super.dispose();
  }
}

/// Compact MD3 Focus Timer pill button that shows live countdown when active
/// and opens a clean preset / control popover on tap.
class FocusTimerPill extends StatelessWidget {
  const FocusTimerPill({super.key, required this.timer});

  final FocusTimerController timer;

  Future<void> _openSheet(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => _FocusTimerSheet(timer: timer),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: timer,
      builder: (context, _) {
        final active = timer.isActive || timer.completed;
        if (!active) {
          return IconButton(
            key: const ValueKey('focus-timer-btn'),
            tooltip: l10n.focusTimerTitle,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: MeowoControl.toolbarIconConstraints,
            onPressed: () => _openSheet(context),
            icon: const Icon(Icons.timer_outlined, size: MeowoIconSize.md),
          );
        }
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: ActionChip(
            key: const ValueKey('focus-timer-active-pill'),
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            backgroundColor: timer.completed
                ? scheme.tertiaryContainer
                : scheme.primaryContainer,
            side: BorderSide.none,
            avatar: Icon(
              timer.running
                  ? Icons.timer_rounded
                  : (timer.completed
                      ? Icons.check_circle_outline_rounded
                      : Icons.pause_circle_outline_rounded),
              size: 16,
              color: timer.completed
                  ? scheme.onTertiaryContainer
                  : scheme.onPrimaryContainer,
            ),
            label: Text(
              timer.formattedTime,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: timer.completed
                    ? scheme.onTertiaryContainer
                    : scheme.onPrimaryContainer,
              ),
            ),
            onPressed: () => _openSheet(context),
          ),
        );
      },
    );
  }
}

class _FocusTimerSheet extends StatelessWidget {
  const _FocusTimerSheet({required this.timer});

  final FocusTimerController timer;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: ListenableBuilder(
          listenable: timer,
          builder: (context, _) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                Text(
                  l10n.focusTimerTitle,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: 148,
                  height: 148,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox.expand(
                        child: CircularProgressIndicator(
                          value: timer.progress,
                          strokeWidth: 7,
                          backgroundColor: scheme.surfaceContainerHighest,
                          strokeCap: StrokeCap.round,
                        ),
                      ),
                      Text(
                        timer.formattedTime,
                        key: const ValueKey('focus-timer-readout'),
                        style: Theme.of(context).textTheme.headlineMedium
                            ?.copyWith(
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                      ),
                    ],
                  ),
                ),
                if (timer.completed) ...[
                  const SizedBox(height: 10),
                  Text(
                    l10n.focusTimerDone,
                    style: TextStyle(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final mins in FocusTimerController.presetsMinutes)
                      ChoiceChip(
                        key: ValueKey('focus-preset-$mins'),
                        label: Text('${mins}m'),
                        selected: timer.totalSeconds == mins * 60,
                        onSelected: (_) => timer.selectPresetMinutes(mins),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('focus-timer-reset'),
                      onPressed: timer.reset,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(l10n.focusTimerReset),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.icon(
                      key: const ValueKey('focus-timer-toggle'),
                      onPressed: timer.toggle,
                      icon: Icon(
                        timer.running
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 20,
                      ),
                      label: Text(
                        timer.running
                            ? l10n.focusTimerPause
                            : (timer.isActive
                                ? l10n.focusTimerResume
                                : l10n.focusTimerStart),
                      ),
                    ),
                  ],
                ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
