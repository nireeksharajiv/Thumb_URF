import 'package:flutter/material.dart';

import 'app_ui.dart';

class AppSectionCard extends StatelessWidget {
  const AppSectionCard({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      AppCard(padding: const EdgeInsets.all(20), child: child);
}
