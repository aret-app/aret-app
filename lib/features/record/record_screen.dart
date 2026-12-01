/// Recording a hike: GPS in the background, saved on the device, uploaded later (tracks-svc).
library;

import 'package:material_ui/material_ui.dart';

import '../../app/placeholder.dart';

/// The record section; recording comes after the background-location spike (ADR-0022).
class RecordScreen extends StatelessWidget {
  const RecordScreen({super.key});

  @override
  Widget build(BuildContext context) => const SectionPlaceholder(
    icon: Icons.fiber_manual_record,
    title: 'Record',
    text: 'Recording a hike comes after testing GPS in the background on real phones.',
  );
}
