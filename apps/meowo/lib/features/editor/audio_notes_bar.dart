import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'audio_notes.dart';

/// Compact glassmorphic floating Audio Notes studio bar docked inside
/// [EditorScreen] for live lecture recording, waveform visualization,
/// variable-speed playback, and synced ink scrubbing.
class AudioNotesBar extends StatelessWidget {
  const AudioNotesBar({
    super.key,
    required this.audio,
    required this.onClose,
  });

  final AudioNoteController audio;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: audio,
      builder: (context, _) {
        final recording = audio.isRecording;
        final session = audio.activeSession;

        return Material(
          key: const ValueKey('audio-notes-bar'),
          color: MeowoSurface.floatingColor(scheme).withValues(alpha: 0.97),
          elevation: 6,
          shadowColor: scheme.shadow.withValues(alpha: 0.22),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MeowoRadius.lg),
            side: BorderSide(
              color: recording
                  ? scheme.error.withValues(alpha: 0.55)
                  : MeowoSurface.dividerColor(scheme),
              width: recording ? 1.2 : 0.9,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final textScale = MediaQuery.textScalerOf(context).scale(1.0);
                final compact = constraints.maxWidth < 400 || textScale > 1.35;
                if (recording) {
                  return _buildRecordingPanel(
                    context,
                    l10n,
                    scheme,
                    compact: compact,
                  );
                }
                if (session != null) {
                  return _buildPlaybackPanel(
                    context,
                    l10n,
                    scheme,
                    session,
                    compact: compact,
                  );
                }
                return _buildSessionPickerColumn(
                  context,
                  l10n,
                  scheme,
                  compact: compact,
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _buildWaveformStrip(ColorScheme scheme) {
    final levels = audio.waveform;
    return LayoutBuilder(
      builder: (context, box) {
        final maxBars = (box.maxWidth / 6.0).floor().clamp(6, levels.length);
        final slice = levels.sublist(levels.length - maxBars);
        return SizedBox(
          height: 24,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              for (final amp in slice)
                Container(
                  width: 3,
                  height: (amp * 22.0).clamp(3.0, 22.0),
                  decoration: BoxDecoration(
                    color: scheme.error.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildRecordingPanel(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme, {
    required bool compact,
  }) {
    final timerChip = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: scheme.error,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          formatAudioTime(audio.recordingElapsedMs),
          key: const ValueKey('audio-record-timer'),
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
            color: scheme.error,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        if (audio.liveCueCount > 0) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '${audio.liveCueCount}',
              key: const ValueKey('audio-live-cue-count'),
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: scheme.onPrimaryContainer,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ],
    );

    final stopButton = FilledButton.icon(
      key: const ValueKey('audio-stop-btn'),
      style: FilledButton.styleFrom(
        backgroundColor: scheme.error,
        foregroundColor: scheme.onError,
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      ),
      onPressed: audio.isBusy
          ? null
          : () {
              unawaited(HapticFeedback.mediumImpact());
              unawaited(
                audio.stopAndSaveRecording(
                  defaultTitleBuilder: (n) => l10n.audioDefaultTitle(n),
                ),
              );
            },
      icon: const Icon(Icons.stop_rounded, size: 17),
      label: Text(
        l10n.audioStopSave,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );

    if (compact) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              timerChip,
              const SizedBox(width: 10),
              Expanded(child: _buildWaveformStrip(scheme)),
            ],
          ),
          const SizedBox(height: 6),
          Align(alignment: Alignment.centerRight, child: stopButton),
        ],
      );
    }

    return Row(
      children: [
        timerChip,
        const SizedBox(width: 10),
        Expanded(child: _buildWaveformStrip(scheme)),
        const SizedBox(width: 8),
        stopButton,
      ],
    );
  }

  Widget _buildPlaybackPanel(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
    AudioNoteSession session, {
    required bool compact,
  }) {
    final dur = audio.durationMs > 0 ? audio.durationMs : 1;
    final pos = audio.positionMs.clamp(0, dur);
    final speedLabel = audio.playbackSpeed == audio.playbackSpeed.roundToDouble()
        ? '${audio.playbackSpeed.round()}×'
        : '${audio.playbackSpeed}×';

    final playBtn = IconButton.filledTonal(
      key: const ValueKey('audio-play-pause-btn'),
      tooltip: audio.isPlaying ? l10n.audioPause : l10n.audioPlay,
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      onPressed: () => unawaited(audio.togglePlayPause()),
      icon: MeowoIconSwap(
        child: Icon(
          audio.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
          key: ValueKey(audio.isPlaying),
          size: 20,
        ),
      ),
    );

    final speedBtn = Tooltip(
      message: l10n.audioSpeed,
      child: TextButton(
        key: const ValueKey('audio-speed-btn'),
        style: TextButton.styleFrom(
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.symmetric(horizontal: 6),
        ),
        onPressed: () => unawaited(audio.cycleSpeed()),
        child: Text(
          speedLabel,
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );

    final closeBtn = IconButton(
      key: const ValueKey('audio-playback-close'),
      tooltip: l10n.close,
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      onPressed: () => unawaited(audio.stopPlayback()),
      icon: const Icon(Icons.close_rounded, size: 18),
    );

    final slider = SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 3,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
      ),
      child: Slider(
        key: const ValueKey('audio-playback-slider'),
        value: pos.toDouble(),
        min: 0,
        max: dur.toDouble(),
        onChanged: (v) => unawaited(audio.seekTo(v.round())),
      ),
    );

    final timeText = Text(
      '${formatAudioTime(pos)} / ${formatAudioTime(dur)}',
      key: const ValueKey('audio-playback-time'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: MeowoType.captionStyle(
        scheme.onSurfaceVariant,
        tabularFigures: true,
      ),
    );

    if (compact) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              playBtn,
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      session.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    timeText,
                  ],
                ),
              ),
              speedBtn,
              closeBtn,
            ],
          ),
          slider,
        ],
      );
    }

    return Row(
      children: [
        playBtn,
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      session.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  timeText,
                ],
              ),
              slider,
            ],
          ),
        ),
        const SizedBox(width: 4),
        speedBtn,
        closeBtn,
      ],
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    AppLocalizations l10n,
    AudioNoteSession session,
  ) async {
    final confirmed = await showMeowoDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(session.title),
        content: Text(l10n.audioDeleteConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('audio-delete-confirm-btn'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await audio.deleteSession(session);
    }
  }

  Widget _buildSessionPickerColumn(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme, {
    required bool compact,
  }) {
    final sessions = audio.sessions;
    final recordButton = FilledButton.tonalIcon(
      key: const ValueKey('audio-record-btn'),
      style: FilledButton.styleFrom(
        minimumSize: const Size(44, 44),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      ),
      onPressed: audio.isBusy
          ? null
          : () {
              unawaited(HapticFeedback.selectionClick());
              unawaited(audio.startRecording());
            },
      icon: Icon(
        Icons.fiber_manual_record_rounded,
        size: 15,
        color: scheme.error,
      ),
      label: Text(
        l10n.audioRecord,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.mic_none_rounded, size: 19, color: scheme.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                l10n.audioNotesTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (!audio.readOnly && !compact) ...[
              recordButton,
              const SizedBox(width: 4),
            ],
            IconButton(
              key: const ValueKey('audio-bar-close'),
              tooltip: l10n.close,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              onPressed: onClose,
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
          ],
        ),
        if (!audio.readOnly && compact) ...[
          const SizedBox(height: 6),
          Align(alignment: Alignment.centerLeft, child: recordButton),
        ],
        if (audio.errorCode != null) ...[
          const SizedBox(height: 6),
          Text(
            switch (audio.errorCode) {
              'permission_denied' => l10n.audioPermissionDenied,
              'unsupported' => l10n.audioUnsupported,
              'save_failed' => l10n.saveFailedBody,
              'record_interrupted' => l10n.audioRecordInterrupted,
              _ => l10n.errorGeneric,
            },
            key: const ValueKey('audio-error-text'),
            style: TextStyle(fontSize: 12, color: scheme.error),
          ),
          if (audio.hasPendingRecording && !audio.isRecording) ...[
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  key: const ValueKey('audio-retry-save'),
                  onPressed: audio.isBusy
                      ? null
                      : () => unawaited(
                          audio.stopAndSaveRecording(
                            defaultTitleBuilder: (n) =>
                                l10n.audioDefaultTitle(n),
                          ),
                        ),
                  child: Text(l10n.retry),
                ),
                TextButton(
                  key: const ValueKey('audio-discard-pending'),
                  onPressed: audio.isBusy ? null : audio.discardPendingRecording,
                  style: TextButton.styleFrom(foregroundColor: scheme.error),
                  child: Text(l10n.delete),
                ),
              ],
            ),
          ],
        ],
        if (sessions.isEmpty) ...[
          const SizedBox(height: 6),
          Text(
            l10n.audioEmpty,
            style: MeowoType.captionStyle(scheme.onSurfaceVariant),
          ),
        ] else ...[
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: compact ? 104 : 132),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: sessions.length,
              separatorBuilder: (_, _) => const SizedBox(height: 4),
              itemBuilder: (context, idx) {
                final s = sessions[idx];
                return InkWell(
                  key: ValueKey('audio-session-${s.id}'),
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => unawaited(audio.playSession(s)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.play_circle_outline_rounded,
                          size: 20,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                s.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelMedium
                                    ?.copyWith(fontWeight: FontWeight.w600),
                              ),
                              Text(
                                '${formatAudioTime(s.durationMs)} · ${l10n.audioSyncedStrokes(s.cues.length)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: MeowoType.captionStyle(
                                  scheme.onSurfaceVariant,
                                  tabularFigures: true,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!audio.readOnly)
                          IconButton(
                            key: ValueKey('audio-delete-${s.id}'),
                            tooltip: l10n.delete,
                            constraints: const BoxConstraints(
                              minWidth: 44,
                              minHeight: 44,
                            ),
                            onPressed: () =>
                                unawaited(_confirmDelete(context, l10n, s)),
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              size: 18,
                              color: scheme.error,
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}
