// Basic smoke test — verifies core pure logic without booting the full app
// (the app root needs platform channels: secure storage, speech, etc.).

import 'package:flutter_test/flutter_test.dart';

import 'package:pronote/core/data/default_templates.dart';
import 'package:pronote/core/data/section_defaults.dart';

void main() {
  test('default template library includes the shared built-ins', () {
    final ids = kDefaultTemplates.map((t) => t.id).toSet();
    expect(ids.contains('soap'), isTrue);
    expect(ids.contains('birp-note'), isTrue);
    expect(ids.contains('dap-note'), isTrue);
  });

  test('buildDefaultSectionSettings synthesizes styled defaults', () {
    final settings =
        buildDefaultSectionSettings(['Subjective', 'Objective', 'Assessment', 'Plan']);
    expect(settings, hasLength(4));
    expect(settings.first.title, 'Subjective');
    expect(settings.first.styling, 'paragraph'); // narrative section
    expect(settings[1].styling, 'bullet');
    expect(settings.first.content, isNotEmpty); // shared content hints applied
  });
}
