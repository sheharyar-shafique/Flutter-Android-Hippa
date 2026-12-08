import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/data/default_templates.dart';
import '../../core/data/section_defaults.dart';
import '../../core/models/note.dart';
import '../../core/theme/app_theme.dart';
import '../../widgets/app_shell.dart';
import '../notes/notes_controller.dart';
import '../templates/templates_controller.dart';
import 'recording_controller.dart';

/// Mirrors frontend/src/pages/CapturePage.tsx (Twofold-style mobile layout):
///
///   • Bottom tab bar: "New Visit" | "Notes" (with unread badge)
///   • Notes tab: All/Unread tabs + search + date-grouped list
///   • New Visit tab: patient (autocomplete + New Patient modal), template,
///     session type, Capture Conversation split button with a dropdown menu
///     (Dictate / Text to Note / Upload)
///   • Recording: "Listening" headline + live level bars + END pill w/ timer
///   • Processing: spinner + stage text

// Web capture page accent — indigo, not the brand emerald.
const _indigo300 = Color(0xFFA5B4FC);
const _indigo400 = Color(0xFF818CF8);
const _indigo500 = Color(0xFF6366F1);
const _indigo600 = Color(0xFF4F46E5);

const _kPronouns = ['She/Her', 'He/Him', 'They/Them'];

enum _MobileView { visit, notes }

/// Short title for a note in the panel — topic, else template name.
String _noteTitle(ClinicalNote note) {
  final topic = note.content.topic ?? note.content.customSections['topic'];
  if (topic != null && topic.trim().isNotEmpty) return topic.trim();
  final tpl =
      kDefaultTemplates.where((t) => t.id == note.templateId).firstOrNull;
  return tpl?.name ?? note.templateId ?? 'Clinical Note';
}

class CaptureScreen extends ConsumerStatefulWidget {
  const CaptureScreen({super.key});

  @override
  ConsumerState<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends ConsumerState<CaptureScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shakeCtrl;
  bool _showShake = false;

  _MobileView _view = _MobileView.visit;

  // Notes panel state
  String _notesTab = 'all'; // 'all' | 'unread'
  final _notesSearchCtrl = TextEditingController();

  // Form state
  final _patientCtrl = TextEditingController();
  final _patientFocus = FocusNode();
  bool _showPatientSuggestions = false;
  String _sessionType = 'in-person'; // 'in-person' | 'virtual'
  bool _usingHeadphones = false;

  final MenuController _captureMenu = MenuController();

  @override
  void initState() {
    super.initState();
    _shakeCtrl = AnimationController(
      duration: const Duration(milliseconds: 400),
      vsync: this,
    );
    _patientCtrl.text = ref.read(recordingControllerProvider).patientName;
    _patientFocus.addListener(() {
      setState(() => _showPatientSuggestions = _patientFocus.hasFocus);
    });
  }

  @override
  void dispose() {
    _shakeCtrl.dispose();
    _notesSearchCtrl.dispose();
    _patientCtrl.dispose();
    _patientFocus.dispose();
    super.dispose();
  }

  void _triggerShake() {
    setState(() => _showShake = true);
    _shakeCtrl.forward(from: 0).whenComplete(() {
      if (mounted) setState(() => _showShake = false);
    });
  }

  void _toast(String msg, {required Color color}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      backgroundColor: color,
      content: Text(msg, style: const TextStyle(color: Colors.white)),
      behavior: SnackBarBehavior.floating,
    ));
  }

  Future<void> _startRecording() async {
    final name = _patientCtrl.text.trim();
    if (name.isEmpty) {
      _toast('Please enter the patient name before recording.',
          color: AppColors.danger);
      return;
    }
    ref.read(recordingControllerProvider.notifier).setPatient(name: name);
    await ref.read(recordingControllerProvider.notifier).start();
  }

  Future<void> _stopRecording() async {
    final ok = await ref.read(recordingControllerProvider.notifier).stop();
    if (!ok) _triggerShake();
  }

  Future<void> _openNewPatientModal() async {
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => const _NewPatientDialog(),
    );
    if (result != null) {
      setState(() => _patientCtrl.text = result.$1);
      ref.read(recordingControllerProvider.notifier).setPatient(
            name: result.$1,
            pronoun: result.$2 == '-' ? '' : result.$2,
          );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(recordingControllerProvider);
    final notesState = ref.watch(notesListControllerProvider);
    final unreadCount = notesState.notes.where((n) => !n.isRead).length;

    // Auto-navigate to the new note when generation completes — then reset so
    // returning to Capture shows a fresh form (mirrors web handleStopRecording).
    //
    // Act ONLY on the transition into `done`. clearPatient() below changes the
    // state while the phase is still `done` (reset() is async and only swaps
    // the state after its first await), and every state change re-runs this
    // listener synchronously. Without the `prev` check the listener re-entered
    // itself until the stack overflowed: hundreds of refresh() + go() calls
    // for ONE note, which could freeze the app ("Pronote isn't responding").
    ref.listen<RecordingState>(recordingControllerProvider, (prev, next) {
      final justFinished = next.phase == RecordingPhase.done &&
          next.createdNote != null &&
          prev?.phase != RecordingPhase.done;
      if (justFinished) {
        final id = next.createdNote!.id;
        ref.read(recordingControllerProvider.notifier).reset();
        ref.read(recordingControllerProvider.notifier).clearPatient();
        ref.read(notesListControllerProvider.notifier).refresh();
        _patientCtrl.clear();
        context.go('/notes/$id');
      }
      if (next.phase == RecordingPhase.error &&
          next.error != null &&
          next.error != prev?.error) {
        _toast(next.error!, color: AppColors.danger);
      }
    });

    final isProcessing = state.phase == RecordingPhase.finalising ||
        state.phase == RecordingPhase.uploading;

    return AppShell(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _view == _MobileView.notes
                  ? _NotesPanel(
                      notesState: notesState,
                      tab: _notesTab,
                      searchCtrl: _notesSearchCtrl,
                      onTabChanged: (t) => setState(() => _notesTab = t),
                      onChanged: () => setState(() {}),
                    )
                  : _buildCaptureBody(state, isProcessing),
            ),
            // ═══ Bottom tab bar: New Visit | Notes ═══
            Container(
              decoration: BoxDecoration(
                color: AppColors.slate900.withValues(alpha: 0.95),
                border: const Border(
                    top: BorderSide(color: Color(0x99334155))),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _TabBarButton(
                      icon: Icons.note_add_outlined,
                      label: 'New Visit',
                      active: _view == _MobileView.visit,
                      onTap: () => setState(() => _view = _MobileView.visit),
                    ),
                  ),
                  Container(width: 1, height: 48, color: const Color(0x99334155)),
                  Expanded(
                    child: _TabBarButton(
                      icon: Icons.list,
                      label: 'Notes',
                      active: _view == _MobileView.notes,
                      badge: unreadCount,
                      onTap: () => setState(() => _view = _MobileView.notes),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCaptureBody(RecordingState state, bool isProcessing) {
    if (isProcessing) return _ProcessingView(state: state);
    if (state.isActive) {
      return _RecordingView(
        state: state,
        sessionType: _sessionType,
        showShake: _showShake,
        shakeAnim: _shakeCtrl,
        onStop: _stopRecording,
        onPause: () => ref.read(recordingControllerProvider.notifier).pause(),
        onResume: () => ref.read(recordingControllerProvider.notifier).resume(),
        onDiscard: () async {
          await ref.read(recordingControllerProvider.notifier).reset();
        },
      );
    }
    return _buildForm(state);
  }

  // ── IDLE: capture form ────────────────────────────────────────────────────
  Widget _buildForm(RecordingState state) {
    final templatesState = ref.watch(templatesControllerProvider);
    final myTemplates = templatesState.myTemplates.isEmpty
        ? templatesState.allTemplates
        : templatesState.myTemplates;
    final selectedId = myTemplates.any((t) => t.id == state.selectedTemplateId)
        ? state.selectedTemplateId
        : (myTemplates.isNotEmpty ? myTemplates.first.id : 'soap');

    final names = ref.watch(recentPatientNamesProvider).value ?? const <String>[];
    final query = _patientCtrl.text.trim().toLowerCase();
    final suggestions = names
        .where((n) => query.isEmpty || n.toLowerCase().contains(query))
        .take(8)
        .toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 512),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Patient Name — underline field with clear button
              TextField(
                controller: _patientCtrl,
                focusNode: _patientFocus,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(color: Colors.white, fontSize: 14),
                decoration: InputDecoration(
                  hintText: 'Patient Name',
                  hintStyle:
                      const TextStyle(color: AppColors.slate500, fontSize: 14),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
                  enabledBorder: const UnderlineInputBorder(
                    borderSide: BorderSide(color: AppColors.slate600),
                  ),
                  focusedBorder: const UnderlineInputBorder(
                    borderSide: BorderSide(color: _indigo400),
                  ),
                  suffixIcon: _patientCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close,
                              size: 14, color: AppColors.slate500),
                          onPressed: () {
                            setState(() => _patientCtrl.clear());
                            ref
                                .read(recordingControllerProvider.notifier)
                                .clearPatient();
                          },
                        )
                      : null,
                ),
              ),

              // Patient autocomplete suggestions
              if (_showPatientSuggestions && names.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(top: 4),
                  constraints: const BoxConstraints(maxHeight: 240),
                  decoration: BoxDecoration(
                    color: AppColors.slate800.withValues(alpha: 0.97),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0x1FFFFFFF)),
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final name in suggestions)
                          InkWell(
                            onTap: () {
                              setState(() {
                                _patientCtrl.text = name;
                                _patientFocus.unfocus();
                              });
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 10),
                              child: Row(
                                children: [
                                  Container(
                                    width: 24,
                                    height: 24,
                                    decoration: BoxDecoration(
                                      color:
                                          _indigo500.withValues(alpha: 0.2),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Center(
                                      child: Text(
                                        name.isNotEmpty
                                            ? name[0].toUpperCase()
                                            : '?',
                                        style: const TextStyle(
                                            color: _indigo400,
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 14)),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        const Divider(color: Color(0x14FFFFFF), height: 1),
                        InkWell(
                          onTap: () {
                            _patientFocus.unfocus();
                            _openNewPatientModal();
                          },
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                                horizontal: 16, vertical: 12),
                            child: Row(
                              children: [
                                Icon(Icons.add, size: 14, color: _indigo400),
                                SizedBox(width: 8),
                                Text('New Patient',
                                    style: TextStyle(
                                        color: _indigo400,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600)),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 20),

              // Template
              _FormRow(
                label: 'Template',
                child: _SelectShell(
                  child: DropdownButton<String>(
                    value: selectedId,
                    isExpanded: true,
                    underline: const SizedBox(),
                    dropdownColor: AppColors.slate800,
                    icon: const Icon(Icons.keyboard_arrow_down,
                        size: 16, color: AppColors.slate500),
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    items: [
                      for (final t in myTemplates)
                        DropdownMenuItem(
                            value: t.id, child: Text(t.name.toUpperCase())),
                    ],
                    onChanged: (id) {
                      if (id == null) return;
                      final tpl =
                          myTemplates.where((t) => t.id == id).firstOrNull;
                      ref.read(recordingControllerProvider.notifier).setTemplate(
                            id,
                            sectionSettings: tpl?.sectionSettings ??
                                buildDefaultSectionSettings(tpl?.sections),
                            templateSections: tpl?.sections,
                          );
                      ref.read(templatesControllerProvider.notifier).select(id);
                    },
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Session type
              _FormRow(
                label: 'Session type',
                child: _SelectShell(
                  child: DropdownButton<String>(
                    value: _sessionType,
                    isExpanded: true,
                    underline: const SizedBox(),
                    dropdownColor: AppColors.slate800,
                    icon: const Icon(Icons.keyboard_arrow_down,
                        size: 16, color: AppColors.slate500),
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    items: const [
                      DropdownMenuItem(
                          value: 'in-person', child: Text('In person')),
                      DropdownMenuItem(value: 'virtual', child: Text('Virtual')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _sessionType = v);
                    },
                  ),
                ),
              ),

              // Headphones toggle — only when Virtual (visual parity with web)
              if (_sessionType == 'virtual') ...[
                const SizedBox(height: 16),
                Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: const Color(0x99334155)),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Row(
                    children: [
                      Expanded(
                        child: _HeadphoneSegment(
                          label: 'Not using Headphones',
                          selected: !_usingHeadphones,
                          onTap: () => setState(() => _usingHeadphones = false),
                        ),
                      ),
                      Container(
                          width: 1, height: 40, color: const Color(0x99334155)),
                      Expanded(
                        child: _HeadphoneSegment(
                          label: 'Using Headphones',
                          selected: _usingHeadphones,
                          onTap: () => setState(() => _usingHeadphones = true),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 28),

              // Capture Conversation split button
              Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: _indigo500.withValues(alpha: 0.25),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Material(
                        color: Colors.transparent,
                        child: Ink(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                                colors: [_indigo500, _indigo600]),
                          ),
                          child: InkWell(
                            onTap: _startRecording,
                            child: const Padding(
                              padding: EdgeInsets.symmetric(vertical: 14),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.mic, color: Colors.white, size: 18),
                                  SizedBox(width: 10),
                                  Text('Capture Conversation',
                                      style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    MenuAnchor(
                      controller: _captureMenu,
                      style: MenuStyle(
                        backgroundColor: WidgetStatePropertyAll(
                            AppColors.slate800.withValues(alpha: 0.97)),
                        shape: WidgetStatePropertyAll(RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: const BorderSide(color: Color(0x1FFFFFFF)),
                        )),
                      ),
                      menuChildren: [
                        _CaptureMenuItem(
                          icon: Icons.chat_bubble_outline,
                          label: 'Dictate Session Summary',
                          onTap: () => context.push('/dictation'),
                        ),
                        _CaptureMenuItem(
                          icon: Icons.text_fields,
                          label: 'Text to Note',
                          onTap: () => context.push('/text-to-note'),
                        ),
                        _CaptureMenuItem(
                          icon: Icons.upload_outlined,
                          label: 'Upload Recording',
                          onTap: () => context.push('/upload'),
                        ),
                      ],
                      child: Material(
                        color: Colors.transparent,
                        child: Ink(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                                colors: [_indigo600, Color(0xFF4338CA)]),
                            border: Border(
                              left: BorderSide(color: Color(0x4D818CF8)),
                            ),
                          ),
                          child: InkWell(
                            onTap: () => _captureMenu.isOpen
                                ? _captureMenu.close()
                                : _captureMenu.open(),
                            child: const SizedBox(
                              width: 46,
                              height: 48,
                              child: Icon(Icons.keyboard_arrow_down,
                                  color: Colors.white, size: 18),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              if (state.phase == RecordingPhase.error && state.error != null) ...[
                const SizedBox(height: 14),
                Text(
                  state.error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: AppColors.danger, fontSize: 12.5, height: 1.4),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ── Bottom tab bar button ────────────────────────────────────────────────────
class _TabBarButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final int badge;
  final VoidCallback onTap;

  const _TabBarButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.badge = 0,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? _indigo400 : AppColors.slate400;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: color),
            const SizedBox(width: 8),
            Text(label,
                style: TextStyle(
                    color: color, fontSize: 14, fontWeight: FontWeight.w600)),
            if (badge > 0) ...[
              const SizedBox(width: 8),
              Container(
                constraints: const BoxConstraints(minWidth: 19),
                height: 19,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: _indigo500,
                  borderRadius: BorderRadius.circular(50),
                ),
                child: Center(
                  child: Text('$badge',
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

// ── Notes panel (All/Unread + search + date-grouped list) ───────────────────
class _NotesPanel extends ConsumerWidget {
  final NotesListState notesState;
  final String tab;
  final TextEditingController searchCtrl;
  final ValueChanged<String> onTabChanged;
  final VoidCallback onChanged;

  const _NotesPanel({
    required this.notesState,
    required this.tab,
    required this.searchCtrl,
    required this.onTabChanged,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = searchCtrl.text.trim().toLowerCase();
    var notes = notesState.notes;
    if (tab == 'unread') notes = notes.where((n) => !n.isRead).toList();
    if (q.isNotEmpty) {
      notes = notes.where((n) {
        final patient = (n.patientName ?? '').toLowerCase();
        final title = _noteTitle(n).toLowerCase();
        return patient.contains(q) || title.contains(q);
      }).toList();
    }

    // Group by created date label — mirrors web groupNotesByDate.
    final groups = <String, List<ClinicalNote>>{};
    for (final n in notes) {
      final label = DateFormat('MMM d, yyyy').format(n.createdAt.toLocal());
      groups.putIfAbsent(label, () => []).add(n);
    }

    return Column(
      children: [
        // All / Unread tabs
        Container(
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Color(0x99334155))),
          ),
          child: Row(
            children: [
              Expanded(
                child: _PanelTab(
                  label: 'All',
                  active: tab == 'all',
                  onTap: () => onTabChanged('all'),
                ),
              ),
              Expanded(
                child: _PanelTab(
                  label: 'Unread',
                  active: tab == 'unread',
                  onTap: () => onTabChanged('unread'),
                ),
              ),
            ],
          ),
        ),
        // Search
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
          child: TextField(
            controller: searchCtrl,
            onChanged: (_) => onChanged(),
            style: const TextStyle(color: Colors.white, fontSize: 14),
            decoration: InputDecoration(
              hintText: 'Search by title or patient',
              hintStyle:
                  const TextStyle(color: AppColors.slate500, fontSize: 14),
              prefixIcon:
                  const Icon(Icons.search, size: 16, color: AppColors.slate500),
              isDense: true,
              filled: true,
              fillColor: const Color(0x0AFFFFFF),
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: const BorderSide(color: Color(0x99334155)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide:
                    BorderSide(color: _indigo500.withValues(alpha: 0.4)),
              ),
            ),
          ),
        ),
        // List
        Expanded(
          child: notesState.loading && notes.isEmpty
              ? const Center(
                  child: CircularProgressIndicator(color: _indigo400))
              : notes.isEmpty
                  ? const Center(
                      child: Text('No notes found',
                          style: TextStyle(
                              color: AppColors.slate500, fontSize: 14)),
                    )
                  : RefreshIndicator(
                      color: _indigo400,
                      backgroundColor: AppColors.slate800,
                      onRefresh: () => ref
                          .read(notesListControllerProvider.notifier)
                          .refresh(),
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          for (final entry in groups.entries) ...[
                            Container(
                              width: double.infinity,
                              color: const Color(0x05FFFFFF),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 8),
                              child: Text(entry.key,
                                  style: const TextStyle(
                                      color: AppColors.slate500,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600)),
                            ),
                            for (final note in entry.value)
                              _NotePanelItem(note: note),
                          ],
                        ],
                      ),
                    ),
        ),
      ],
    );
  }
}

class _PanelTab extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;
  const _PanelTab(
      {required this.label, required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: active ? _indigo400 : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Center(
          child: Text(label,
              style: TextStyle(
                  color: active ? _indigo400 : AppColors.slate400,
                  fontSize: 14,
                  fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }
}

class _NotePanelItem extends StatelessWidget {
  final ClinicalNote note;
  const _NotePanelItem({required this.note});

  @override
  Widget build(BuildContext context) {
    final created = note.createdAt.toLocal();
    final dateStr =
        '${DateFormat('MMM d, yyyy').format(created)}, ${DateFormat('h:mm a').format(created)}';
    return InkWell(
      onTap: () => context.push('/notes/${note.id}'),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: note.isRead
              ? Colors.transparent
              : _indigo500.withValues(alpha: 0.03),
          border:
              const Border(bottom: BorderSide(color: Color(0x991E293B))),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!note.isRead)
              Container(
                width: 8,
                height: 8,
                margin: const EdgeInsets.only(top: 5, right: 8),
                decoration: const BoxDecoration(
                  color: _indigo400,
                  shape: BoxShape.circle,
                ),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    note.patientName ?? 'Unknown Patient',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: note.isRead ? AppColors.slate300 : Colors.white,
                      fontSize: 14,
                      fontWeight:
                          note.isRead ? FontWeight.w700 : FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _noteTitle(note),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: note.isRead
                          ? AppColors.slate400
                          : AppColors.slate300,
                      fontSize: 12,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(dateStr,
                      style: const TextStyle(
                          color: AppColors.slate500, fontSize: 11)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Form row / select shells ────────────────────────────────────────────────
class _FormRow extends StatelessWidget {
  final String label;
  final Widget child;
  const _FormRow({required this.label, required this.child});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 100,
          child: Text(label,
              style: const TextStyle(
                  color: AppColors.slate400,
                  fontSize: 14,
                  fontWeight: FontWeight.w500)),
        ),
        const SizedBox(width: 16),
        Expanded(child: child),
      ],
    );
  }
}

class _SelectShell extends StatelessWidget {
  final Widget child;
  const _SelectShell({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: const Color(0x0AFFFFFF),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0x99334155)),
      ),
      child: child,
    );
  }
}

class _HeadphoneSegment extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _HeadphoneSegment(
      {required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        color: selected
            ? _indigo500.withValues(alpha: 0.15)
            : const Color(0x05FFFFFF),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.headphones,
                size: 15, color: selected ? _indigo300 : AppColors.slate400),
            const SizedBox(width: 6),
            Flexible(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: selected ? _indigo300 : AppColors.slate400,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500)),
            ),
          ],
        ),
      ),
    );
  }
}

class _CaptureMenuItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _CaptureMenuItem(
      {required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return MenuItemButton(
      onPressed: onTap,
      child: SizedBox(
        width: 220,
        child: Row(
          children: [
            Icon(icon, size: 16, color: AppColors.slate400),
            const SizedBox(width: 12),
            Text(label,
                style: const TextStyle(color: Colors.white, fontSize: 14)),
          ],
        ),
      ),
    );
  }
}

// ── RECORDING view ──────────────────────────────────────────────────────────
class _RecordingView extends ConsumerWidget {
  final RecordingState state;
  final String sessionType;
  final bool showShake;
  final AnimationController shakeAnim;
  final VoidCallback onStop;
  final VoidCallback onPause;
  final VoidCallback onResume;
  final VoidCallback onDiscard;

  const _RecordingView({
    required this.state,
    required this.sessionType,
    required this.showShake,
    required this.shakeAnim,
    required this.onStop,
    required this.onPause,
    required this.onResume,
    required this.onDiscard,
  });

  String _formatTime(Duration d) {
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final paused = state.phase == RecordingPhase.paused;
    final templatesState = ref.watch(templatesControllerProvider);
    final tplName = templatesState.allTemplates
            .where((t) => t.id == state.selectedTemplateId)
            .firstOrNull
            ?.name ??
        state.selectedTemplateId;

    final remaining = state.remainingMin.inSeconds;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 512),
          child: Column(
            children: [
              // Patient & session info
              const Text('Recording session for',
                  style: TextStyle(color: AppColors.slate400, fontSize: 14)),
              const SizedBox(height: 2),
              Text(state.patientName,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                '${sessionType == 'in-person' ? 'In person' : 'Virtual'} • $tplName',
                style:
                    const TextStyle(color: AppColors.slate500, fontSize: 12),
              ),
              const SizedBox(height: 28),

              // Listening header + level bars
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(paused ? 'Paused' : 'Listening',
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 30,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.5)),
                  _LevelBars(level: state.audioLevel, active: !paused),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  paused
                      ? 'Recording is paused — resume when you are ready.'
                      : sessionType == 'virtual'
                          ? 'Keep the call audible to this device — listening to your microphone.'
                          : 'Try to keep the device close to the conversation.',
                  style:
                      const TextStyle(color: AppColors.slate400, fontSize: 14),
                ),
              ),
              // Live transcript preview
              if (state.liveTranscript.isNotEmpty ||
                  state.liveInterim.isNotEmpty) ...[
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  constraints: const BoxConstraints(maxHeight: 150),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0x0AFFFFFF),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0x14FFFFFF)),
                  ),
                  child: SingleChildScrollView(
                    reverse: true,
                    child: Text.rich(
                      TextSpan(children: [
                        if (state.liveTranscript.isNotEmpty)
                          TextSpan(
                            text: state.liveTranscript,
                            style: const TextStyle(
                                color: AppColors.slate300,
                                fontSize: 12.5,
                                height: 1.5),
                          ),
                        if (state.liveInterim.isNotEmpty)
                          TextSpan(
                            text:
                                '${state.liveTranscript.isNotEmpty ? ' ' : ''}${state.liveInterim}',
                            style: const TextStyle(
                                color: AppColors.slate500,
                                fontSize: 12.5,
                                height: 1.5),
                          ),
                      ]),
                    ),
                  ),
                ),
              ],
              if (state.processingMessage.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(state.processingMessage,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: AppColors.slate400, fontSize: 11.5)),
              ],
              const SizedBox(height: 28),

              // Controls: END pill + pause/resume + discard
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedBuilder(
                    animation: shakeAnim,
                    builder: (context, child) {
                      final t = shakeAnim.value;
                      final dx = showShake
                          ? (t < 1 ? (6 * (1 - t) * ((t * 4).floor().isEven ? -1 : 1)) : 0.0)
                          : 0.0;
                      return Transform.translate(
                          offset: Offset(dx.toDouble(), 0), child: child);
                    },
                    child: Material(
                      color: state.meetsMinDuration
                          ? _indigo600
                          : _indigo600.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: onStop,
                        child: Container(
                          height: 56,
                          padding:
                              const EdgeInsets.symmetric(horizontal: 28),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.mic,
                                  color: Colors.white, size: 20),
                              const SizedBox(width: 10),
                              const Text('END',
                                  style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 17,
                                      fontWeight: FontWeight.w700)),
                              const SizedBox(width: 10),
                              Text('(${_formatTime(state.elapsed)})',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      fontFeatures: [
                                        FontFeature.tabularFigures()
                                      ])),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  _SquareControl(
                    color: paused ? AppColors.emerald600 : _indigo600,
                    icon: paused ? Icons.play_arrow : Icons.pause,
                    onTap: paused ? onResume : onPause,
                  ),
                  const SizedBox(width: 12),
                  _SquareControl(
                    color: _indigo600,
                    icon: Icons.delete_outline,
                    onTap: onDiscard,
                  ),
                ],
              ),

              // Minimum-duration hint
              if (!state.meetsMinDuration) ...[
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.schedule,
                        size: 12, color: AppColors.warning),
                    const SizedBox(width: 6),
                    Text(
                      'Minimum ${kRecordingMinDuration.inSeconds}s — ${remaining}s remaining',
                      style: const TextStyle(
                          color: AppColors.warning,
                          fontSize: 12,
                          fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: 160,
                  height: 4,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(50),
                    child: LinearProgressIndicator(
                      value: state.minProgress,
                      backgroundColor: const Color(0x1AFFFFFF),
                      color: AppColors.warning,
                    ),
                  ),
                ),
              ],
              // 2-hour cap warning
              if (state.warnApproachingLimit) ...[
                const SizedBox(height: 14),
                const Text(
                  '⏰ Recording will auto-stop in 5 minutes (2-hour max)',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: AppColors.warning,
                      fontSize: 11,
                      fontWeight: FontWeight.w700),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SquareControl extends StatelessWidget {
  final Color color;
  final IconData icon;
  final VoidCallback onTap;
  const _SquareControl(
      {required this.color, required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: SizedBox(
          width: 56,
          height: 56,
          child: Icon(icon, color: Colors.white, size: 20),
        ),
      ),
    );
  }
}

// ── Live level bars (10 bars driven by mic RMS) ─────────────────────────────
class _LevelBars extends StatelessWidget {
  final double level;
  final bool active;
  const _LevelBars({required this.level, required this.active});

  // Per-bar weights give the meter a natural frequency-spectrum shape.
  static const _weights = [0.55, 0.8, 1.0, 0.9, 1.1, 0.75, 0.95, 0.7, 0.85, 0.6];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 32,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < _weights.length; i++) ...[
            AnimatedContainer(
              duration: const Duration(milliseconds: 90),
              width: 6,
              height: active
                  ? (32 * (0.18 + (level * _weights[i] * 1.5)).clamp(0.18, 1.0))
                  : 32 * 0.18,
              decoration: BoxDecoration(
                color: active ? Colors.white : AppColors.slate600,
                borderRadius: BorderRadius.circular(50),
              ),
            ),
            if (i < _weights.length - 1) const SizedBox(width: 3),
          ],
        ],
      ),
    );
  }
}

// ── PROCESSING view ─────────────────────────────────────────────────────────
class _ProcessingView extends StatelessWidget {
  final RecordingState state;
  const _ProcessingView({required this.state});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(48),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
              width: 56,
              height: 56,
              child: CircularProgressIndicator(
                  strokeWidth: 4, color: _indigo500),
            ),
            const SizedBox(height: 20),
            const Text('Processing your recording...',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(
              state.processingMessage.isNotEmpty
                  ? state.processingMessage
                  : 'Generating clinical notes with AI — typically 15-30 seconds',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.slate400, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}

// ── New Patient modal ───────────────────────────────────────────────────────
class _NewPatientDialog extends StatefulWidget {
  const _NewPatientDialog();

  @override
  State<_NewPatientDialog> createState() => _NewPatientDialogState();
}

class _NewPatientDialogState extends State<_NewPatientDialog> {
  final _nameCtrl = TextEditingController();
  String _pronoun = '-';

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  void _create() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    Navigator.pop(context, (name, _pronoun));
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.slate900,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0x1FFFFFFF)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('New Patient',
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 19,
                              fontWeight: FontWeight.w900)),
                      SizedBox(height: 4),
                      Text("Please add the patient's name and pronoun",
                          style: TextStyle(
                              color: AppColors.slate400, fontSize: 13)),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close,
                      size: 18, color: AppColors.slate500),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                // Pronoun dropdown
                Container(
                  width: 120,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: const Color(0x0DFFFFFF),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0x1FFFFFFF)),
                  ),
                  child: DropdownButton<String>(
                    value: _pronoun,
                    isExpanded: true,
                    underline: const SizedBox(),
                    dropdownColor: AppColors.slate800,
                    icon: const Icon(Icons.keyboard_arrow_down,
                        size: 14, color: AppColors.slate400),
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    items: [
                      for (final p in ['-', ..._kPronouns])
                        DropdownMenuItem(value: p, child: Text(p)),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _pronoun = v);
                    },
                  ),
                ),
                const SizedBox(width: 12),
                // Name input
                Expanded(
                  child: TextField(
                    controller: _nameCtrl,
                    autofocus: true,
                    onSubmitted: (_) => _create(),
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    decoration: InputDecoration(
                      hintText: 'Patient Name',
                      hintStyle: const TextStyle(
                          color: AppColors.slate500, fontSize: 14),
                      filled: true,
                      fillColor: const Color(0x0DFFFFFF),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 13),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide:
                            const BorderSide(color: Color(0x1FFFFFFF)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                            color: _indigo500.withValues(alpha: 0.5)),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel',
                      style: TextStyle(
                          color: AppColors.slate300,
                          fontSize: 14,
                          fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 8),
                Material(
                  color: Colors.transparent,
                  child: Ink(
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                          colors: [_indigo500, _indigo600]),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: _create,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                            horizontal: 24, vertical: 10),
                        child: Text('Create',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
