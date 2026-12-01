import 'package:material_ui/material_ui.dart';

import '../../shared/widgets/loading_feedback.dart';

class WorkVerificationLoading extends StatelessWidget {
  const WorkVerificationLoading({super.key});

  @override
  Widget build(BuildContext context) =>
      const PageLoading(label: 'Loading work verification');
}
