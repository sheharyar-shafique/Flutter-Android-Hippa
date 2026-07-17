import '../models/template.dart';

// ──────────────────────────────────────────────────────────────────────────────
// Shared per-section defaults — 1:1 port of frontend/src/data/sectionDefaults.ts.
//
// These are the SINGLE SOURCE OF TRUTH for how a section should be styled when
// the user hasn't explicitly customized it. Both the Template Editor (where the
// user can override them) and the capture/dictation/upload flows (where we
// synthesize settings for built-in templates that carry none) import from here.
//
// Why this exists: built-in templates have no `sectionSettings`, so before this
// the bullet/paragraph + concise/detailed preferences never reached the AI for
// them — every built-in note came back as detailed prose. Synthesizing defaults
// here lets us send the styling intent for built-ins too.
// ──────────────────────────────────────────────────────────────────────────────

/// Default content hints for common SOAP-style sections.
const Map<String, String> kDefaultSectionContent = {
  'Subjective': "The patient's reported symptoms and medical history.",
  'Objective':
      'Any observable and measurable findings about the patient from the conversation.\n\nInclude the following subsections if relevant:\nVital Signs\nPhysical Exam Results\nDiagnostic Test Results and Labs',
  'Assessment':
      'Combine subjective and objective data to list detailed diagnoses.\nFor each diagnosis - begin with the diagnosis title, followed by its assessment.',
  'Plan': 'For each diagnosis listed in the assessment, provide a detailed plan.',
  'Chief Complaint': 'The primary reason the patient is seeking care today.',
  'HPI': "A detailed narrative of the patient's present illness.",
  'Review of Systems':
      'Systematic review of body systems relevant to the chief complaint.',
  'Physical Exam': 'Documented findings from the physical examination.',
  'Medical Decision Making':
      'Clinical reasoning supporting the diagnosis and treatment plan.',
  'Follow-Up': 'Instructions for follow-up care and next steps.',
  'Patient Instructions':
      'Compose a detailed and well-structured formal email from the doctor to the patient, summarizing the consultation and providing comprehensive care and treatment instructions.',
};

/// Sections that default to paragraph styling (everything else defaults to bullet).
const Map<String, String> kDefaultSectionStyling = {
  'Subjective': 'paragraph',
  'Chief Complaint': 'paragraph',
  'HPI': 'paragraph',
  'Medical Decision Making': 'paragraph',
};

/// The default styling/verbosity for a single section title.
SectionSetting defaultSectionSetting(String title) {
  return SectionSetting(
    title: title,
    verbosity: 'detailed',
    styling: kDefaultSectionStyling[title] ?? 'bullet',
    content: kDefaultSectionContent[title] ?? '',
    stylingInstructions: '',
  );
}

/// Synthesize a full `List<SectionSetting>` from a template's section titles,
/// using the shared defaults above. Used for built-in templates that don't
/// carry their own sectionSettings so their styling preferences still reach
/// the AI.
List<SectionSetting> buildDefaultSectionSettings(List<String>? sections) {
  if (sections == null || sections.isEmpty) return const [];
  return sections.map(defaultSectionSetting).toList();
}
