import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:record/record.dart';

import '../../core/api/audio_api.dart';

/// Deepgram WebSocket streaming recorder — Dart port of the web app's
/// `frontend/src/services/deepgram.ts` (DeepgramRecorder).
///
/// Replaces the previous record-to-file → upload → Whisper batch flow with a
/// true real-time streaming connection. Audio chunks are piped to Deepgram as
/// they're recorded; transcripts come back within ~300ms. On Stop, the
/// transcript is already complete — only the GPT note-generation call remains,
/// so wait time is constant regardless of whether the recording was 1 minute
/// or 2 hours. This also removes Whisper's 25 MB upload ceiling that long
/// mobile recordings used to hit.
///
///   AudioRecorder.startStream (PCM16) ──chunks──► WebSocket ──► Deepgram
///                                                                   │
///                                                        transcript events
///                                                                   │
///                                             onTranscript(final, interim)
///
/// Differences from the web port, by platform necessity:
///   - The browser streams containerized Opus from MediaRecorder; here we
///     stream raw PCM16 @16kHz mono, so `encoding/sample_rate/channels`
///     query params are added for Deepgram.
///   - Browser WebSocket auth rides in the subprotocol; dart:io lets us pass
///     a proper `Authorization: Token <key>` header instead.
enum DeepgramStatus { idle, connecting, recording, paused, stopping, stopped, error }

class DeepgramTranscript {
  /// Text accumulated since the start of the session (final chunks only).
  final String finalText;

  /// The most recent NON-final partial; updates rapidly as the user speaks.
  final String interimText;

  const DeepgramTranscript({required this.finalText, required this.interimText});

  /// Convenience: finalText + interim for display.
  String get displayText =>
      finalText + (interimText.isNotEmpty ? (finalText.isNotEmpty ? ' ' : '') + interimText : '');
}

class DeepgramRecorder {
  DeepgramRecorder({
    required Future<DeepgramTokenResult> Function() fetchToken,
    required this.onTranscript,
    required this.onStatusChange,
    required this.onError,
    this.onAudioLevel,
  }) : _fetchToken = fetchToken;

  final Future<DeepgramTokenResult> Function() _fetchToken;
  final void Function(DeepgramTranscript update) onTranscript;
  final void Function(DeepgramStatus status, String? detail) onStatusChange;
  final void Function(Object error) onError;

  /// Normalized 0..1 microphone level, computed from each PCM chunk — drives
  /// the "Listening" level bars (web reads an AnalyserNode; here we RMS the
  /// raw samples we're already streaming).
  final void Function(double level)? onAudioLevel;

  // PCM16 mono @16kHz — Deepgram's recommended raw-audio config for speech.
  static const int _sampleRate = 16000;

  static const int _maxReconnectAttempts = 5;
  static const Duration _reconnectBaseDelay = Duration(seconds: 1);

  final AudioRecorder _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _audioSub;
  WebSocket? _ws;
  StreamSubscription? _wsSub;
  Timer? _keepaliveTimer;

  String _finalText = '';
  String _interimText = '';
  DeepgramStatus _status = DeepgramStatus.idle;

  // Tracks the diarization speaker of the last appended word so consecutive
  // same-speaker finals continue one labeled line instead of repeating labels.
  int? _lastSpeaker;

  // The Deepgram WS may close mid-recording (network blip, server rotation).
  // Tracked so onDone handlers don't fire spurious "stopped" status when we
  // actually want to reconnect.
  bool _intentionalClose = false;
  bool _isReconnecting = false;
  int _reconnectAttempts = 0;
  Completer<void>? _closeCompleter;

  DeepgramStatus get status => _status;
  String get transcript => _finalText.trim();

  void _setStatus(DeepgramStatus s, [String? detail]) {
    _status = s;
    onStatusChange(s, detail);
  }

  void _emitTranscript() {
    onTranscript(DeepgramTranscript(finalText: _finalText, interimText: _interimText));
  }

  Future<void> start() async {
    if (_status != DeepgramStatus.idle) {
      throw StateError('Cannot start: recorder is in $_status state');
    }
    _setStatus(DeepgramStatus.connecting, 'Connecting to transcription...');

    try {
      // 1. Mint a temporary Deepgram token via our backend.
      final tokenData = await _fetchToken();

      // 2. Open the WebSocket before audio starts flowing.
      await _connectWebSocket(tokenData);

      // 3. Start the microphone PCM stream. Same capture hygiene as the old
      //    flow — mono with echo cancellation / noise suppression / AGC.
      final stream = await _recorder.startStream(const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: _sampleRate,
        numChannels: 1,
        echoCancel: true,
        noiseSuppress: true,
        autoGain: true,
      ));

      _audioSub = stream.listen((chunk) {
        final ws = _ws;
        if (ws != null && ws.readyState == WebSocket.open) {
          ws.add(chunk);
        }
        // During a brief reconnect window chunks are silently dropped —
        // the accumulated transcript is preserved (mirrors web behavior).
        if (onAudioLevel != null) onAudioLevel!(_rmsLevel(chunk));
      });

      _setStatus(DeepgramStatus.recording);
    } catch (err) {
      await _cleanup();
      _setStatus(DeepgramStatus.error, err.toString());
      rethrow;
    }
  }

  // ── WebSocket setup (reusable for initial connect + reconnects) ──────────
  Future<void> _connectWebSocket(DeepgramTokenResult tokenData) async {
    // Close any existing WS cleanly before opening a new one.
    await _closeWs();
    _stopKeepalive();

    final params = <String, String>{
      ...tokenData.streamingParams,
      // Raw PCM needs explicit format params (the browser sends containerized
      // Opus, so the backend doesn't include these).
      'encoding': 'linear16',
      'sample_rate': '$_sampleRate',
      'channels': '1',
    };
    final query = params.entries
        .map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
        .join('&');
    final wsUrl = 'wss://api.deepgram.com/v1/listen?$query';

    final ws = await WebSocket.connect(
      wsUrl,
      headers: {'Authorization': 'Token ${tokenData.token}'},
    ).timeout(const Duration(seconds: 10),
        onTimeout: () => throw TimeoutException('WebSocket open timeout after 10s'));

    _ws = ws;
    _closeCompleter = Completer<void>();

    // Wire incoming Deepgram messages → transcript callbacks.
    _wsSub = ws.listen(
      (dynamic message) {
        if (message is! String) return;
        try {
          final msg = jsonDecode(message);
          if (msg is! Map) return;
          final channel = msg['channel'];
          if (msg['type'] == 'Results' || (channel is Map && channel['alternatives'] != null)) {
            // Healthy transcript — reset the reconnect counter.
            _reconnectAttempts = 0;
            final alternatives = (channel as Map?)?['alternatives'];
            final alt = alternatives is List && alternatives.isNotEmpty
                ? alternatives.first as Map?
                : null;
            final text = (alt?['transcript'] ?? '') as String;
            if (text.isNotEmpty) {
              if (msg['is_final'] == true) {
                _appendFinal(alt, text);
              } else {
                _interimText = text.trim();
              }
              _emitTranscript();
            }
          }
        } catch (_) {
          // Non-JSON message — ignore.
        }
      },
      onDone: () {
        _stopKeepalive();
        _closeCompleter?.complete();
        if (_intentionalClose) return;
        // Unintentional close mid-recording — attempt automatic reconnection.
        // The mic stream stays running so audio capture never cuts out.
        _attemptReconnect();
      },
      onError: (Object _) {
        // Socket-level error; onDone follows and drives the reconnect.
      },
      cancelOnError: false,
    );

    // Keepalive — Deepgram closes idle connections after ~10s of silence
    // (e.g. the patient is briefly quiet, or recording is paused).
    _keepaliveTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      final w = _ws;
      if (w != null && w.readyState == WebSocket.open) {
        w.add(jsonEncode({'type': 'KeepAlive'}));
      }
    });
  }

  /// RMS of a PCM16-LE chunk, normalized to 0..1 with a speech-friendly boost.
  static double _rmsLevel(Uint8List chunk) {
    if (chunk.length < 2) return 0;
    final samples = chunk.buffer.asInt16List(
        chunk.offsetInBytes, chunk.lengthInBytes ~/ 2);
    // Sample sparsely — full precision isn't needed for a VU meter.
    const stride = 8;
    double sum = 0;
    var n = 0;
    for (var i = 0; i < samples.length; i += stride) {
      final s = samples[i] / 32768.0;
      sum += s * s;
      n++;
    }
    if (n == 0) return 0;
    final rms = sum / n;
    // sqrt + gain: typical speech RMS is quiet, so scale up like the web's
    // `v * 1.5` boost on analyser bins.
    final level = (rms > 0 ? (rms * 40) : 0).clamp(0.0, 1.0);
    return level.toDouble();
  }

  /// Append a final transcript chunk, preserving Deepgram's speaker
  /// diarization instead of discarding it (mirrors newest web deepgram.ts).
  /// Each word carries a speaker index; consecutive same-speaker words are
  /// grouped into labeled lines ("Speaker 0: ..."), which the note-generation
  /// prompt uses to attribute statements to the clinician vs the patient far
  /// more reliably than inference from raw text. Falls back to plain text
  /// when diarization is absent.
  void _appendFinal(Map? alt, String text) {
    final rawWords = alt?['words'];
    final words = rawWords is List ? rawWords : const [];
    final hasSpeakers = words.isNotEmpty &&
        words.any((w) => w is Map && w['speaker'] is num);

    if (hasSpeakers) {
      for (final raw in words) {
        if (raw is! Map) continue;
        final token =
            ((raw['punctuated_word'] ?? raw['word'] ?? '') as String).trim();
        if (token.isEmpty) continue;
        final spk = raw['speaker'] is num
            ? (raw['speaker'] as num).toInt()
            : (_lastSpeaker ?? 0);
        if (spk != _lastSpeaker) {
          _finalText += '${_finalText.isNotEmpty ? '\n' : ''}Speaker $spk: $token';
          _lastSpeaker = spk;
        } else {
          _finalText += ' $token';
        }
      }
      _interimText = '';
      return;
    }

    // Plain (non-diarized) final. If we were mid-labeled-line, break to a
    // fresh line so unattributed text never merges into a speaker's.
    if (_lastSpeaker != null) {
      _finalText += '\n';
      _lastSpeaker = null;
    }
    final joiner = _finalText.isNotEmpty &&
            !_finalText.endsWith(' ') &&
            !_finalText.endsWith('\n')
        ? ' '
        : '';
    _finalText += joiner + text.trim();
    _interimText = '';
  }

  // ── Auto-reconnect logic ──────────────────────────────────────────────────
  Future<void> _attemptReconnect() async {
    if (_intentionalClose || _isReconnecting) return;
    if (_status == DeepgramStatus.stopping ||
        _status == DeepgramStatus.stopped ||
        _status == DeepgramStatus.idle) {
      return;
    }

    if (_reconnectAttempts >= _maxReconnectAttempts) {
      onError(Exception(
        'Deepgram disconnected and reconnection failed after $_maxReconnectAttempts attempts. '
        'Transcript captured so far has been preserved.',
      ));
      _setStatus(DeepgramStatus.error, 'Connection lost — could not reconnect');
      return;
    }

    _isReconnecting = true;
    _reconnectAttempts++;

    // Exponential backoff: 1s, 2s, 4s, 8s, 16s.
    final delay = _reconnectBaseDelay * (1 << (_reconnectAttempts - 1));
    onStatusChange(
      DeepgramStatus.connecting,
      'Reconnecting ($_reconnectAttempts/$_maxReconnectAttempts)...',
    );

    await Future<void>.delayed(delay);

    // Bail if user stopped recording during the backoff wait.
    if (_intentionalClose ||
        _status == DeepgramStatus.stopping ||
        _status == DeepgramStatus.stopped) {
      _isReconnecting = false;
      return;
    }

    try {
      // Mint a fresh token — the old one may have expired.
      final tokenData = await _fetchToken();
      await _connectWebSocket(tokenData);
      _isReconnecting = false;
      _setStatus(_status == DeepgramStatus.paused ? DeepgramStatus.paused : DeepgramStatus.recording);
    } catch (_) {
      _isReconnecting = false;
      // Try again (recursive — respects _maxReconnectAttempts).
      await _attemptReconnect();
    }
  }

  Future<void> pause() async {
    if (_status != DeepgramStatus.recording) return;
    try {
      await _recorder.pause();
    } catch (_) {
      // Some platforms can't pause a PCM stream — the readyState guard plus
      // the paused status keeps semantics identical either way.
    }
    _setStatus(DeepgramStatus.paused);
  }

  Future<void> resume() async {
    if (_status != DeepgramStatus.paused) return;
    try {
      await _recorder.resume();
    } catch (_) {}
    _setStatus(DeepgramStatus.recording);
  }

  /// Stop recording and wait for Deepgram to flush any in-flight transcripts.
  /// Returns the final committed transcript text.
  Future<String> stop() async {
    if (_status == DeepgramStatus.idle || _status == DeepgramStatus.stopped) {
      return transcript;
    }
    _setStatus(DeepgramStatus.stopping);
    _intentionalClose = true;
    _stopKeepalive();

    // Stop the mic first so no new audio chunks are produced.
    try {
      await _audioSub?.cancel();
      _audioSub = null;
      await _recorder.stop();
    } catch (_) {}

    // Tell Deepgram we're done sending audio. It flushes pending transcripts
    // and closes. We wait up to 5 seconds — usually it's <500ms.
    final ws = _ws;
    if (ws != null && ws.readyState == WebSocket.open) {
      try {
        ws.add(jsonEncode({'type': 'CloseStream'}));
      } catch (_) {}
      final closer = _closeCompleter;
      if (closer != null && !closer.isCompleted) {
        await closer.future.timeout(const Duration(seconds: 5), onTimeout: () {});
      }
    }

    await _cleanup();
    _setStatus(DeepgramStatus.stopped);
    return transcript;
  }

  /// Hard-stop without waiting — used on screen dispose or hard errors.
  Future<void> abort() async {
    _intentionalClose = true;
    _isReconnecting = false;
    await _cleanup();
    _setStatus(DeepgramStatus.idle);
  }

  void _stopKeepalive() {
    _keepaliveTimer?.cancel();
    _keepaliveTimer = null;
  }

  Future<void> _closeWs() async {
    await _wsSub?.cancel();
    _wsSub = null;
    try {
      await _ws?.close();
    } catch (_) {}
    _ws = null;
  }

  Future<void> _cleanup() async {
    _stopKeepalive();
    try {
      await _audioSub?.cancel();
    } catch (_) {}
    _audioSub = null;
    try {
      if (await _recorder.isRecording() || await _recorder.isPaused()) {
        await _recorder.stop();
      }
    } catch (_) {}
    await _closeWs();
  }

  Future<void> dispose() async {
    await abort();
    _recorder.dispose();
  }
}
