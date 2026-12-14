import 'package:flutter/material.dart';

import 'lab_commands.dart';

class LabWebView extends StatelessWidget {
  final String url;
  final void Function(Map<String, dynamic> message) onMessage;
  final LabCommands? commands;
  const LabWebView({super.key, required this.url, required this.onMessage, this.commands});

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
