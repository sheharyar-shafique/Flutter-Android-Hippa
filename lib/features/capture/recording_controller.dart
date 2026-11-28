import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/api/api_client.dart';
import '../../core/api/audio_api.dart';
import '../../core/api/notes_api.dart';
import '../../core/data/default_templates.dart';
import '../../core/data/section_defaults.dart';
import '../../core/models/note.dart';
import '../../core/models/template.dart';
import '../../core/platform/screen_awake.dart';
import 'deepgram_recorder.dart';

/// Mirrors the web's MIN/MAX/WARNING constants in CapturePage.tsx (lines 26-34)
/// — DO NOT diverge. UI logic depends on these matching across platforms.
const Duration kRecordingMinDuration = Duration(seconds: 20);
const Duration kRecordingMaxDuration = Duration(hours: 2);
const Duration kRecordingWarnAt = Duration(hours: 1, minutes: 55);

enum RecordingPhase { idle, recording, paused, finalising, uploading, done, error }

class RecordingState {
  final RecordingPhase phase;
  final Duration elapsed;
  final String? recordedFilePath;
  final double uploadProgress;
  final ClinicalNote? createdNote;
  final String? error;
  final bool warnApproachingLimit;

  /// Live transcription (Deepgram streaming — mirrors web's liveTranscript /
  /// liveInterim). `liveTranscript` holds committed text; `liveInterim` the
  /// rapidly-updating partial phrase.
  final String liveTranscript;
  final String liveInterim;

  /// Live microphone level (0..1) — drives the "Listening" bars.
  final double audioLevel;

  /// Patient name attached to this session (web's `patientName`). Required
  /// before the user can start recording — the web throws a toast if empty
  /// (CapturePage.tsx:208).
  final String patientName;

  /// Optional pronoun ("She/Her" / "He/Him" / "They/Them"). Empty when none
  /// selected — matches web behaviour.
  final String patientPronoun;

  /// Template id selected for this session ("soap", "psychiatry", etc.).
  final String selectedTemplateId;

  /// Per-section formatting preferences resolved from the selected template.
  final List<SectionSetting>? sectionSettings;

  /// Section titles of the selected template — sent as `templateSections` to
  /// /audio/generate-note as a prompt fallback (mirrors web).
  final List<String>? templateSections;

  /// Status message shown during multi-step processing.
  final String processingMessage;

  const RecordingState({
    this.phase = RecordingPhase.idle,
    this.elapsed = Duration.zero,
    this.recordedFilePath,
    this.uploadProgress = 0,
    this.createdNote,
    this.error,
    this.warnApproachingLimit = false,
    this.liveTranscript = '',
    this.liveInterim = '',
    this.audioLevel = 0,
    this.patientName = '',
    this.patientPronoun = '',
    this.selectedTemplateId = 'soap',
    this.sectionSettings,
    this.templateSections,
    this.processingMessage = '',
  });

  bool get isActive => phase == RecordingPhase.recording || phase == RecordingPhase.paused;
  bool get meetsMinDuration => elapsed >= kRecordingMinDuration;
  Duration get remainingMin =>
      kRecordingMinDuration - elapsed > Duration.zero
          ? kRecordingMinDuration - elapsed
          : Duration.zero;

  double get minProgress {
    final n = elapsed.inMilliseconds / kRecordingMinDuration.inMilliseconds;
    return n > 1 ? 1 : n;
  }

  RecordingState copyWith({
    RecordingPhase? phase,
    Duration? elapsed,
    String? recordedFilePath,
    double? uploadProgress,
    ClinicalNote? createdNote,
    String? error,
    bool? warnApproachingLimit,
    String? liveTranscript,
    String? liveInterim,
    double? audioLevel,
    String? patientName,
    String? patientPronoun,
    String? selectedTemplateId,
    List<SectionSetting>? sectionSettings,
    List<String>? templateSections,
    String? processingMessage,
    bool clearError = false,
    bool clearNote = false,
    bool clearSectionSettings = false,
  }) {
    return RecordingState(
      phase: phase ?? this.phase,
      elapsed: elapsed ?? this.elapsed,
      recordedFilePath: recordedFilePath ?? this.recordedFilePath,
      uploadProgress: uploadProgress ?? this.uploadProgress,
      createdNote: clearNote ? null : (createdNote ?? this.createdNote),
      error: clearError ? null : (error ?? this.error),
      warnApproachingLimit: warnApproachingLimit ?? this.warnApproachingLimit,
      liveTranscript: liveTranscript ?? this.liveTranscript,
      liveInterim: liveInterim ?? this.liveInterim,
      audioLevel: audioLevel ?? this.audioLevel,
      patientName: patientName ?? this.patientName,
      patientPronoun: patientPronoun ?? this.patientPronoun,
      selectedTemplateId: selectedTemplateId ?? this.selectedTemplateId,
      sectionSettings: clearSectionSettings ? null : (sectionSettings ?? this.sectionSettings),
      templateSections: clearSectionSettings ? null : (templateSections ?? this.templateSections),
      processingMessage: processingMessage ?? this.processingMessage,
    );
  }
}

final recordingControllerProvider =
    StateNotifierProvider<RecordingController, RecordingState>((ref) {
  final api = ref.watch(audioApiProvider);
  final notes = ref.watch(notesApiProvider);
  return RecordingController(api: api, notes: notes);
});

class RecordingController extends StateNotifier<RecordingState> {
  RecordingController({required AudioApi api, required NotesApi notes})
      : _api = api,
        _notes = notes,
        super(const RecordingState()) {
    // Hold the screen on while audio is captured or the note is being
    // generated, so an auto-lock can't cut the mic mid-visit.
    addListener((s) => ScreenAwake.set(_keepsScreenOn(s.phase)), fireImmediately: false);
  }

  static bool _keepsScreenOn(RecordingPhase phase) =>
      phase == RecordingPhase.recording ||
      phase == RecordingPhase.finalising ||
      phase == RecordingPhase.uploading;

  final AudioApi _api;
  final NotesApi _notes;
  DeepgramRecorder? _deepgram;
  Timer? _ticker;
  DateTime? _startedAt;
  Duration _accumulated = Duration.zero;
  bool _warned = false;

  void setPatient({String? name, String? pronoun}) {
    state = state.copyWith(
      patientName: name ?? state.patientName,
      patientPronoun: pronoun ?? state.patientPronoun,
    );
  }

  void clearPatient() {
    state = state.copyWith(patientName: '', patientPronoun: '');
  }

  void setTemplate(String id, {List<SectionSetting>? sectionSettings, List<String>? templateSections}) {
    state = state.copyWith(
      selectedTemplateId: id,
      sectionSettings: sectionSettings,
      templateSections: templateSections,
      clearSectionSettings: sectionSettings == null,
    );
  }

  Future<bool> _ensureMicPermission() async {
    final status = await Permission.microphone.request();
    return status.isGranted;
  }

  Future<void> start() async {
    if (state.patientName.trim().isEmpty) {
      state = state.copyWith(
        phase: RecordingPhase.error,
        error: 'Patient name is required to start recording.',
      );
      return;
    }

    state = state.copyWith(
      phase: RecordingPhase.idle,
      elapsed: Duration.zero,
      uploadProgress: 0,
      clearError: true,
      clearNote: true,
      warnApproachingLimit: false,
      liveTranscript: '',
      liveInterim: '',
      processingMessage: '',
    );
    _warned = false;
    _accumulated = Duration.zero;

    if (!await _ensureMicPermission()) {
      state = state.copyWith(
        phase: RecordingPhase.error,
        error: 'Microphone permission denied. Enable it in Settings to record visits.',
      );
      return;
    }

    // Tear down any previous session (shouldn't normally happen, but be safe).
    await _deepgram?.dispose();

    // Live Deepgram streaming — mirrors the web's useRecordingStore. Audio is
    // transcribed in real time; on Stop only note generation remains.
    final recorder = DeepgramRecorder(
      fetchToken: _api.deepgramToken,
      onTranscript: (update) {
        state = state.copyWith(
          liveTranscript: update.finalText,
          liveInterim: update.interimText,
        );
      },
      onStatusChange: (status, detail) {
        if (status == DeepgramStatus.connecting) {
          state = state.copyWith(
            processingMessage: detail ?? 'Connecting to transcription...',
          );
        } else if (status == DeepgramStatus.recording) {
          state = state.copyWith(processingMessage: '');
        } else if (status == DeepgramStatus.error) {
          state = state.copyWith(
            processingMessage: detail ?? 'Transcription error',
          );
        }
      },
      onError: (err) {
        // Non-fatal mid-session errors (e.g. reconnect exhausted). Keep the
        // session alive so Stop can still salvage the captured transcript.
        state = state.copyWith(processingMessage: err.toString());
      },
      onAudioLevel: (level) {
        if (state.phase == RecordingPhase.recording) {
          state = state.copyWith(audioLevel: level);
        }
      },
    );
    _deepgram = recorder;

    try {
      await recorder.start();
    } catch (e) {
      _deepgram = null;
      state = state.copyWith(
        phase: RecordingPhase.error,
        error: e is ApiException ? e.message : 'Could not start transcription: $e',
      );
      return;
    }

    _startedAt = DateTime.now();
    state = state.copyWith(
      phase: RecordingPhase.recording,
      elapsed: Duration.zero,
      processingMessage: '',
    );
    _startTicker();
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 500), (_) {
      final running = _startedAt == null
          ? Duration.zero
          : DateTime.now().difference(_startedAt!);
      final total = _accumulated + running;

      // Hard cap: auto-stop at 2 hours.
      if (total >= kRecordingMaxDuration) {
        stop();
        return;
      }

      state = state.copyWith(
        elapsed: total,
        warnApproachingLimit: total >= kRecordingWarnAt,
      );

      // 5-minute warning, fire once.
      if (!_warned && total >= kRecordingWarnAt) _warned = true;
    });
  }

  Future<void> pause() async {
    if (state.phase != RecordingPhase.recording) return;
    await _deepgram?.pause();
    if (_startedAt != null) {
      _accumulated += DateTime.now().difference(_startedAt!);
    }
    _startedAt = null;
    _ticker?.cancel();
    state = state.copyWith(phase: RecordingPhase.paused);
  }

  Future<void> resume() async {
    if (state.phase != RecordingPhase.paused) return;
    await _deepgram?.resume();
    _startedAt = DateTime.now();
    state = state.copyWith(phase: RecordingPhase.recording);
    _startTicker();
  }

  /// Stop & generate. Mirrors handleStopRecording() from the web. Refuses to
  /// stop if the minimum 20-second floor isn't met (returns false; UI uses
  /// this to trigger the shake animation).
  Future<bool> stop() async {
    if (!state.meetsMinDuration && state.isActive) return false;

    _ticker?.cancel();
    if (_startedAt != null) {
      _accumulated += DateTime.now().difference(_startedAt!);
    }
    _startedAt = null;

    state = state.copyWith(
      phase: RecordingPhase.finalising,
      elapsed: _accumulated,
      processingMessage: 'Finalizing transcription…',
    );

    final recorder = _deepgram;
    String transcriptText = '';
    try {
      transcriptText = (await recorder?.stop() ?? '').trim();
    } catch (_) {
      // Fall through — empty transcript is handled below.
    } finally {
      _deepgram = null;
    }

    if (transcriptText.isEmpty) {
      state = state.copyWith(
        phase: RecordingPhase.error,
        error:
            'Transcription returned no text — the recording may have been silent or transcription failed to start.',
      );
      return true;
    }

    state = state.copyWith(liveTranscript: transcriptText, liveInterim: '');
    await _generateAndCreateNote(transcriptText);
    return true;
  }

  /// Note pipeline after live transcription (mirrors the web):
  /// 1. Generate clinical note with AI from the streamed transcript
  /// 2. Create note in the database
  Future<void> _generateAndCreateNote(String transcriptText) async {
    final recordingDuration = state.elapsed.inSeconds;

    try {
      // ── Step 1: Generate note content with AI ──
      state = state.copyWith(
        phase: RecordingPhase.finalising,
        processingMessage: 'Generating clinical note with AI…',
      );

      // Resolve section titles: explicit selection → bundled template lookup.
      // The initial 'soap' default never passes through setTemplate, so fall
      // back to the bundled library — web always sends settings, so must we.
      final tplSections = state.templateSections ??
          kDefaultTemplates
              .where((t) => t.id == state.selectedTemplateId)
              .firstOrNull
              ?.sections;
      final effectiveSettings = state.sectionSettings ??
          buildDefaultSectionSettings(tplSections);

      final noteResult = await _api.generateNote(
        transcription: transcriptText,
        template: state.selectedTemplateId,
        patientName: state.patientName.isEmpty ? null : state.patientName,
        sectionSettings: effectiveSettings.isEmpty
            ? null
            : effectiveSettings.map((s) => s.toJson()).toList(),
        templateSections: tplSections,
      );

      // ── Step 2: Create note in database ──
      state = state.copyWith(
        processingMessage: 'Saving note…',
      );

      final createdNote = await _notes.create(
        patientName: state.patientName.isEmpty ? 'Unknown Patient' : state.patientName,
        dateOfService: DateTime.now().toIso8601String().split('T')[0],
        template: state.selectedTemplateId,
        content: noteResult.content,
        transcription: transcriptText,
        processingTime: recordingDuration,
      );

      state = state.copyWith(
        phase: RecordingPhase.done,
        createdNote: createdNote,
        uploadProgress: 1,
        processingMessage: 'Note generated successfully!',
      );
    } on ApiException catch (e) {
      state = state.copyWith(phase: RecordingPhase.error, error: e.message);
    } catch (e) {
      state = state.copyWith(phase: RecordingPhase.error, error: 'Processing failed: $e');
    }
  }

  /// Cancel and discard the recording without generating a note. Used by the
  /// "Reset" button on the paused state.
  Future<void> reset() async {
    _ticker?.cancel();
    final recorder = _deepgram;
    _deepgram = null;
    await recorder?.dispose();
    _startedAt = null;
    _accumulated = Duration.zero;
    _warned = false;
    state = const RecordingState().copyWith(
      patientName: state.patientName,
      patientPronoun: state.patientPronoun,
      selectedTemplateId: state.selectedTemplateId,
      sectionSettings: state.sectionSettings,
      templateSections: state.templateSections,
    );
  }

  /// Provides access to existing notes' patient names for the autocomplete
  /// dropdown. Returns most-recent-first, deduplicated, lower-case-collated.
  Future<List<String>> recentPatientNames({int limit = 50}) async {
    try {
      final page = await _notes.list(limit: limit);
      final seen = <String>{};
      final out = <String>[];
      for (final n in page.notes) {
        final name = n.patientName?.trim() ?? '';
        if (name.isEmpty) continue;
        if (!seen.add(name.toLowerCase())) continue;
        out.add(name);
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _deepgram?.dispose();
    ScreenAwake.set(false);
    super.dispose();
  }
}

/// FutureProvider for the patient-autocomplete dropdown.
final recentPatientNamesProvider = FutureProvider.autoDispose<List<String>>((ref) async {
  return ref.read(recordingControllerProvider.notifier).recentPatientNames();
});
