import 'package:flutter/material.dart';

import '../../../core/widgets/section_heading.dart';

/// The small heading above each card on a settings page.
class SettingsSectionLabel extends StatelessWidget {
  const SettingsSectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) =>
      SectionHeading(text, padding: const EdgeInsets.fromLTRB(4, 12, 4, 8));
}
