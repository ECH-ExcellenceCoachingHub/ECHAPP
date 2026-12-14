import 'package:flutter/material.dart';

import 'lab_commands.dart';

/// Non-web platforms open the lab natively or in the browser (see LabLauncher).
class LabFrame extends StatelessWidget {
  final String url;
  final void Function(Map<String, dynamic> message) onMessage;
  final LabCommands? commands;
  const LabFrame({super.key, required this.url, required this.onMessage, this.commands});

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
