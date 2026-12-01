/// Planning: tours to a place and "plan your own route" (places-svc `/v1/tours`, `/v1/plan`).
library;

import 'package:material_ui/material_ui.dart';

import '../../app/placeholder.dart';

/// The plan section; the screens come next.
class PlanScreen extends StatelessWidget {
  const PlanScreen({super.key});

  @override
  Widget build(BuildContext context) => const SectionPlaceholder(
    icon: Icons.route,
    title: 'Plan',
    text: 'Tours to a place and planning your own route come next.',
  );
}
