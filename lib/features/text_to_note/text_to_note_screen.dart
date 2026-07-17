import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_client.dart';
import '../../core/api/audio_api.dart';
import '../../core/api/notes_api.dart';
import '../../core/data/section_defaults.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/app_shell.dart';
import '../patients/patient_storage.dart';
import '../templates/templates_controller.dart';

/// Mirrors frontend/src/pages/TextToNotePage.tsx 1:1 — type a brief session
/// summary and the AI expands it into a complete clinical note.

const int _kMinWords = 20;

const String _kPlaceholder = 'Examples:\n'
    'Client showed improved symptoms of anxiety\n'
    'Patient reported reduced severity of chronic back pain.\n'
    'Physician conducted routine physical examination.\n'
    'Therapist utilized DBT\n'
    'Patient showed signs of improvement\n'
    'Follow up in 2 weeks';

class TextToNoteScreen extends ConsumerStatefulWidget {
  const TextToNoteScreen({super.key});

  @override
  ConsumerState<TextToNoteScreen> createState() => _TextToNoteScreenState();
}

class _TextToNoteScreenState extends ConsumerState<TextToNoteScreen> {
  final _patientCtrl = TextEditingController();
  final _textCtrl = TextEditingController();
  final _durationCtrl = TextEditingController();

  String _sessionType = 'virtual';
  DateTime _sessionTime = DateTime.now();
  String? _templateId;
  bool _generating = false;
  String? _error;

  @override
  void dispose() {
    _patientCtrl.dispose();
    _textCtrl.dispose();
    _durationCtrl.dispose();
    super.dispose();
  }

  int get _wordCount {
    final t = _textCtrl.text.trim();
    return t.isEmpty ? 0 : t.split(RegExp(r'\s+')).length;
  }

  bool get _canGenerate =>
      _wordCount >= _kMinWords && _patientCtrl.text.trim().isNotEmpty && !_generating;

  Future<void> _pickSessionTime() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _sessionTime,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_sessionTime),
    );
    if (time == null) return;
    setState(() {
      _sessionTime = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    });
  }

  Future<void> _generate() async {
    final patientName = _patientCtrl.text.trim();
    if (patientName.isEmpty) {
      setState(() => _error = 'Patient name is required.');
      return;
    }
    if (_wordCount < _kMinWords) {
      setState(() => _error =
          'Please write at least $_kMinWords words (currently $_wordCount).');
      return;
    }

    setState(() {
      _generating = true;
      _error = null;
    });

    try {
      final templatesState = ref.read(templatesControllerProvider);
      final templates = templatesState.myTemplates.isEmpty
          ? templatesState.allTemplates
          : templatesState.myTemplates;
      final selectedId = _templateId ??
          templatesState.selectedTemplateId ??
          (templates.isNotEmpty ? templates.first.id : 'soap');
      final resolvedTpl =
          templates.where((t) => t.id == selectedId).firstOrNull;

      // Session metadata gives the AI context that shorthand text alone lacks,
      // and lands in the stored transcription for the record (mirrors web).
      final metaParts = <String>[
        'Session type: ${_sessionType == 'virtual' ? 'Virtual (telehealth)' : 'In person'}.',
      ];
      final durationMin = int.tryParse(_durationCtrl.text.trim());
      if (durationMin != null && durationMin > 0) {
        metaParts.add('Session duration: $durationMin minutes.');
      }
      metaParts.add(
          'Session time: ${DateFormat('M/d/yyyy, h:mm a').format(_sessionTime)}.');

      final transcription = '${metaParts.join(' ')}\n\n'
          "Clinician's session summary (shorthand notes written by the clinician — expand into a complete note):\n\n"
          '${_textCtrl.text.trim()}';

      // Saved patient context / treatment plan, same as the capture flow.
      final savedContext = await PatientStorage.loadContext(patientName);
      final savedTreatmentPlan = await PatientStorage.loadTreatmentPlan(patientName);

      final effectiveSettings = resolvedTpl?.sectionSettings ??
          buildDefaultSectionSettings(resolvedTpl?.sections);

      final audioApi = ref.read(audioApiProvider);
      final notesApi = ref.read(notesApiProvider);

      final noteResult = await audioApi.generateNote(
        transcription: transcription,
        template: selectedId,
        patientName: patientName,
        sectionSettings: effectiveSettings.isEmpty
            ? null
            : effectiveSettings.map((s) => s.toJson()).toList(),
        patientContext: savedContext.trim().isEmpty ? null : savedContext.trim(),
        treatmentPlan:
            savedTreatmentPlan.trim().isEmpty ? null : savedTreatmentPlan.trim(),
        templateSections: resolvedTpl?.sections,
      );

      final durationSecs =
          (durationMin != null && durationMin > 0) ? durationMin * 60 : null;

      final created = await notesApi.create(
        patientName: patientName,
        dateOfService: DateFormat('yyyy-MM-dd').format(_sessionTime),
        template: selectedId,
        content: noteResult.content,
        transcription: transcription,
        processingTime: durationSecs,
      );

      if (!mounted) return;
      if (noteResult.source == 'mock') {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              '⚠️ Note generated with placeholder data — AI key not configured on server.'),
          backgroundColor: Color(0xFF92400E),
        ));
      }
      context.push('/notes/${created.id}');
      setState(() => _generating = false);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _generating = false;
          _error = e.message;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _generating = false;
          _error = 'Failed to generate note: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final templatesState = ref.watch(templatesControllerProvider);
    final templates = templatesState.myTemplates.isEmpty
        ? templatesState.allTemplates
        : templatesState.myTemplates;
    final selectedId = _templateId ??
        templatesState.selectedTemplateId ??
        (templates.isNotEmpty ? templates.first.id : 'soap');
    final resolvedTpl = templates.where((t) => t.id == selectedId).firstOrNull;
    final wordCount = _wordCount;

    return AppShell(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.slate400,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                onPressed: () =>
                    context.canPop() ? context.pop() : context.go('/capture'),
                icon: const Icon(Icons.arrow_back, size: 16),
                label: const Text('Back to Capture', style: TextStyle(fontSize: 13)),
              ),
              const SizedBox(height: 10),

              // Header
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF818CF8), Color(0xFF7C3AED)],
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.text_fields, color: Colors.white, size: 20),
                  ),
                  const SizedBox(width: 12),
                  const Text('Text to Note',
                      style: TextStyle(
                          color: Colors.white, fontSize: 24, fontWeight: FontWeight.w900)),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                "Type a brief session summary and we'll expand it into a complete clinical note.",
                style: TextStyle(color: AppColors.slate400, fontSize: 13),
              ),
              const SizedBox(height: 20),

              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0x0AFFFFFF),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0x14FFFFFF)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _label(Icons.person_outline, 'Patient', required: true),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _patientCtrl,
                      onChanged: (_) => setState(() {}),
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      decoration: _inputDecoration('Patient Name'),
                    ),
                    const SizedBox(height: 14),

                    _label(Icons.description_outlined, 'Template'),
                    const SizedBox(height: 6),
                    _dropdownShell(
                      DropdownButton<String>(
                        value: templates.any((t) => t.id == selectedId)
                            ? selectedId
                            : (templates.isNotEmpty ? templates.first.id : null),
                        isExpanded: true,
                        underline: const SizedBox(),
                        dropdownColor: AppColors.slate800,
                        icon: const Icon(Icons.keyboard_arrow_down,
                            color: AppColors.slate400),
                        style: const TextStyle(color: Colors.white, fontSize: 14),
                        items: [
                          for (final t in templates)
                            DropdownMenuItem(value: t.id, child: Text(t.name)),
                        ],
                        onChanged: (v) {
                          if (v == null) return;
                          setState(() => _templateId = v);
                          ref.read(templatesControllerProvider.notifier).select(v);
                        },
                      ),
                    ),
                    const SizedBox(height: 14),

                    _label(Icons.videocam_outlined, 'Session type'),
                    const SizedBox(height: 6),
                    _dropdownShell(
                      DropdownButton<String>(
                        value: _sessionType,
                        isExpanded: true,
                        underline: const SizedBox(),
                        dropdownColor: AppColors.slate800,
                        icon: const Icon(Icons.keyboard_arrow_down,
                            color: AppColors.slate400),
                        style: const TextStyle(color: Colors.white, fontSize: 14),
                        items: const [
                          DropdownMenuItem(value: 'virtual', child: Text('Virtual')),
                          DropdownMenuItem(value: 'in-person', child: Text('In person')),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _sessionType = v);
                        },
                      ),
                    ),
                    const SizedBox(height: 14),

                    _label(Icons.schedule, 'Session duration'),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _durationCtrl,
                      keyboardType: TextInputType.number,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      decoration: _inputDecoration('Duration in minutes (optional)'),
                    ),
                    const SizedBox(height: 14),

                    _label(Icons.calendar_today_outlined, 'Session time'),
                    const SizedBox(height: 6),
                    InkWell(
                      onTap: _pickSessionTime,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: double.infinity,
                        padding:
                            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                        decoration: BoxDecoration(
                          color: const Color(0x0DFFFFFF),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0x1AFFFFFF)),
                        ),
                        child: Text(
                          DateFormat('MMM d, yyyy · h:mm a').format(_sessionTime),
                          style: const TextStyle(color: Colors.white, fontSize: 14),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Summary text
                    TextField(
                      controller: _textCtrl,
                      onChanged: (_) => setState(() {}),
                      maxLines: 10,
                      style: const TextStyle(
                          color: Colors.white, fontSize: 14, height: 1.5),
                      decoration: _inputDecoration(_kPlaceholder),
                    ),
                    const SizedBox(height: 12),

                    // Word count
                    Text(
                      'Number of words: $wordCount (minimum $_kMinWords)',
                      style: TextStyle(
                        color: wordCount >= _kMinWords
                            ? AppColors.emerald400
                            : AppColors.slate400,
                        fontSize: 13,
                      ),
                    ),

                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Text(_error!,
                          style: const TextStyle(
                              color: AppColors.danger, fontSize: 12.5, height: 1.4)),
                    ],
                    const SizedBox(height: 16),

                    // Generate button
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: _canGenerate ? _generate : null,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF6366F1),
                          disabledBackgroundColor:
                              const Color(0xFF6366F1).withValues(alpha: 0.35),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                        child: _generating
                            ? const Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  SizedBox(
                                    width: 15,
                                    height: 15,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2, color: Colors.white),
                                  ),
                                  SizedBox(width: 10),
                                  Text('Generating note…',
                                      style: TextStyle(
                                          fontSize: 14, fontWeight: FontWeight.w700)),
                                ],
                              )
                            : const Text('Generate note from text',
                                style: TextStyle(
                                    fontSize: 14, fontWeight: FontWeight.w700)),
                      ),
                    ),

                    if (_generating) ...[
                      const SizedBox(height: 10),
                      Center(
                        child: Text(
                          'Expanding your summary into a complete ${resolvedTpl?.name ?? 'clinical'} note — typically 15–30 seconds…',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              color: AppColors.slate400, fontSize: 11.5),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _label(IconData icon, String text, {bool required = false}) {
    return Row(
      children: [
        Icon(icon, size: 14, color: AppColors.slate400),
        const SizedBox(width: 6),
        Text(text,
            style: const TextStyle(
                color: AppColors.slate300, fontSize: 13, fontWeight: FontWeight.w600)),
        if (required)
          const Text(' *',
              style: TextStyle(color: AppColors.danger, fontSize: 12)),
      ],
    );
  }

  InputDecoration _inputDecoration(String hint) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: AppColors.slate500, fontSize: 13.5, height: 1.5),
      filled: true,
      fillColor: const Color(0x0DFFFFFF),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Color(0x1AFFFFFF)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide:
            BorderSide(color: const Color(0xFF6366F1).withValues(alpha: 0.5)),
      ),
    );
  }

  Widget _dropdownShell(Widget child) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: const Color(0x0DFFFFFF),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0x1AFFFFFF)),
      ),
      child: child,
    );
  }
}
