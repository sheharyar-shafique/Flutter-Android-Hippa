import '../../core/models/note.dart';

/// Maps a template section name (the user-facing label, e.g. "Chief Complaint")
/// onto the NoteContent field key (e.g. "chiefComplaint").
///
/// 1:1 port of the sectionKeyMap object in
/// frontend/src/pages/NoteEditorPage.tsx:216-312. Whenever the web adds a new
/// template that introduces a new section name, mirror the entry here.
const Map<String, String> kSectionKeyMap = {
  // Core SOAP
  'Subjective': 'subjective',
  'Objective': 'objective',
  'Assessment': 'assessment',
  'Plan': 'plan',
  'Patient Instructions': 'instructions',
  'Instructions': 'instructions',

  // General / multi-specialty
  'Chief Complaint': 'chiefComplaint',
  'History of Present Illness': 'historyOfPresentIllness',
  'History': 'historyOfPresentIllness',
  'Review of Systems': 'reviewOfSystems',
  'Physical Exam': 'physicalExam',
  'Physical Examination Findings': 'physicalExam',
  'Assessment & Plan': 'plan',
  'Follow-Up': 'followUp',
  'Follow-Up Schedule': 'followUp',

  // Progress Notes
  'Letter to Patient': 'instructions',

  // Daily Note
  'Patient Identification': 'chiefComplaint',
  'Medical History': 'historyOfPresentIllness',
  'Current Medications': 'reviewOfSystems',

  // HPI
  'Identifying Information': 'chiefComplaint',
  'Past Medical History': 'historyOfPresentIllness',

  // Chart Notes
  'Date & Provider': 'chiefComplaint',
  'Clinical Findings': 'objective',

  // Chronic Care / Wellness
  'Patient Information': 'chiefComplaint',
  'Care Plan': 'plan',
  'Medications': 'reviewOfSystems',
  'Goals & Education': 'instructions',
  'Health Goals': 'chiefComplaint',
  'Lifestyle Assessment': 'subjective',
  'Nutrition': 'objective',
  'Physical Activity': 'assessment',
  'Mental Wellbeing': 'reviewOfSystems',

  // Psychiatry
  'Mental Status Exam': 'physicalExam',
  'Mental Status': 'physicalExam',
  'Safety Assessment': 'medicalDecisionMaking',
  'Presenting Problem': 'chiefComplaint',
  'Diagnosis': 'assessment',
  'Risk Factors': 'medicalDecisionMaking',
  'Social History': 'reviewOfSystems',

  // Mental Health
  'Client Identification': 'chiefComplaint',
  'Session Narrative': 'subjective',
  'Clinical Observations': 'objective',
  'Progress Evaluation': 'assessment',
  'Plan of Action': 'plan',
  'Demographics': 'chiefComplaint',
  'Presenting Concerns': 'subjective',
  'Psychiatric History': 'historyOfPresentIllness',
  'Substance Use History': 'reviewOfSystems',
  'Family History': 'reviewOfSystems',
  'Diagnosis & Treatment Plan': 'plan',

  // Therapy
  'Session Summary': 'subjective',
  'Interventions': 'assessment',
  'Client Response': 'objective',
  'Client Presentation': 'subjective',
  'Progress': 'assessment',

  // Pediatrics
  'Growth & Development': 'objective',
  'Developmental History': 'historyOfPresentIllness',

  // Cardiology
  'Cardiac History': 'historyOfPresentIllness',
  'ECG/Imaging': 'objective',
  'Diagnostic Findings': 'objective',

  // Dermatology
  'Skin Exam': 'physicalExam',
  'Lesion Description': 'objective',
  'Distribution': 'physicalExam',
  'Associated Symptoms': 'reviewOfSystems',

  // Orthopedics
  'Mechanism of Injury': 'historyOfPresentIllness',
  'Imaging': 'objective',
  'Imaging Findings': 'objective',
  'Injury Mechanism': 'historyOfPresentIllness',
};

/// Get the field key for a section label. Falls back to the section name
/// itself (so the web's "promote unknown to customSections" path works).
String sectionKeyFor(String section) =>
    kSectionKeyMap[section] ?? section;

// ──────────────────────────────────────────────────────────────────────────────
// Section-title → JSON-key derivation (dynamic-prompt scheme).
//
// MUST stay identical to the backend's sectionTitleToKey in
// backend/src/routes/audio.ts (and the web's utils/sectionKeys.ts).
// buildDynamicPrompt tells GPT to emit one JSON field per section using THIS
// key; unknown titles fall to the camelCase derivation and are stored under
// custom_sections[key].
// ──────────────────────────────────────────────────────────────────────────────
const Map<String, String> _kSectionTitleToKey = {
  'Subjective': 'subjective',
  'Objective': 'objective',
  'Assessment': 'assessment',
  'Plan': 'plan',
  'Patient Instructions': 'instructions',
  'Instructions': 'instructions',
  'Chief Complaint': 'chiefComplaint',
  'History of Present Illness': 'historyOfPresentIllness',
  'HPI': 'historyOfPresentIllness',
  'Review of Systems': 'reviewOfSystems',
  'Physical Exam': 'physicalExam',
  'Mental Status Exam': 'physicalExam',
  'Medical Decision Making': 'medicalDecisionMaking',
  'Follow-Up': 'followUp',
};

String sectionTitleToKey(String title) {
  final mapped = _kSectionTitleToKey[title];
  if (mapped != null) return mapped;
  final cleaned = title.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
  if (cleaned.isEmpty) return cleaned;
  return cleaned[0].toLowerCase() + cleaned.substring(1);
}

/// Templates generated with the dedicated fixed-key prompts — must stay in
/// sync with ALIGNED_DEDICATED in backend/src/routes/audio.ts and
/// DEDICATED_TEMPLATE_IDS in the web's NoteEditorPage. Only templates whose
/// section titles fully align with the fixed S/O/A/P output fields qualify;
/// everything else generates through the dynamic per-section path with
/// title-derived keys.
const Set<String> kDedicatedTemplateIds = {'soap', 'therapy', 'custom'};

/// Display titles for the fixed content columns, in a sensible clinical
/// order. Each title round-trips back to its key through resolveSectionKey,
/// so editing a derived section writes to the same place the content came
/// from. Mirrors KNOWN_KEY_TITLES in the web's NoteEditorPage.
const List<MapEntry<String, String>> kKnownKeyTitles = [
  MapEntry('chiefComplaint', 'Chief Complaint'),
  MapEntry('historyOfPresentIllness', 'History of Present Illness'),
  MapEntry('subjective', 'Subjective'),
  MapEntry('objective', 'Objective'),
  MapEntry('reviewOfSystems', 'Review of Systems'),
  MapEntry('physicalExam', 'Physical Exam'),
  MapEntry('assessment', 'Assessment'),
  MapEntry('medicalDecisionMaking', 'Medical Decision Making'),
  MapEntry('plan', 'Plan'),
  MapEntry('followUp', 'Follow-Up'),
  MapEntry('instructions', 'Patient Instructions'),
];

/// "currentMedications" → "Current Medications". Round-trips through
/// sectionTitleToKey's camelCase derivation.
String humanizeContentKey(String key) {
  final spaced = key.replaceAllMapped(RegExp(r'([A-Z])'), (m) => ' ${m[1]}').trim();
  if (spaced.isEmpty) return spaced;
  return spaced[0].toUpperCase() + spaced.substring(1);
}

/// LAST-RESORT section resolution: derive the section list from the note's
/// own stored content (mirrors deriveSectionsFromContent in the web's
/// NoteEditorPage). The note always knows what sections it has — so even when
/// its template can't be found anywhere (deleted template, fresh install
/// before the server prefs sync finishes), the editor renders the real
/// content instead of a blank default-SOAP scaffold. This is the guarantee
/// that a generated note can never display as empty.
List<String> deriveSectionsFromContent(NoteContent content) {
  final sections = <String>[];
  for (final entry in kKnownKeyTitles) {
    if (content.getField(entry.key).trim().isNotEmpty) sections.add(entry.value);
  }
  for (final key in content.customSections.keys) {
    if (key == 'topic') continue; // note title, not a section
    if ((content.customSections[key] ?? '').trim().isNotEmpty) {
      sections.add(humanizeContentKey(key));
    }
  }
  return sections;
}

/// Resolve which content-field key a section should read/write — 1:1 port of
/// the web NoteEditorPage's resolveSection candidate chain. Dedicated
/// templates prefer the mapped (fixed S/O/A/P) key; everything else prefers
/// the title-derived dynamic key. Notes from either era resolve via the
/// fallback ordering, and the raw section title is honored last for older
/// notes that stored sections under their labels.
String resolveSectionKey(String? templateId, String section, NoteContent content) {
  final derived = sectionTitleToKey(section);
  final mapped = kSectionKeyMap[section];
  final isDedicated =
      kDedicatedTemplateIds.contains((templateId ?? '').toLowerCase());

  final candidates = (isDedicated ? [mapped, derived] : [derived, mapped])
      .whereType<String>()
      .where((k) => k.isNotEmpty && k != 'customSections')
      .toList();

  for (final k in candidates) {
    if (content.getField(k).isNotEmpty) return k;
  }
  // Older notes sometimes stored the section under its raw title.
  if ((content.customSections[section] ?? '').isNotEmpty) return section;
  // Empty so far — stable write target consistent with the scheme.
  return candidates.isNotEmpty ? candidates.first : derived;
}
