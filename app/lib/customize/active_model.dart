import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core.dart';
import '../desktop.dart';

/// The current cloud route or the local model's vocabulary hints. `known` is
/// false until the core has answered.
class ActiveModel extends StatefulWidget {
  const ActiveModel({super.key, required this.builder});

  final Widget Function(Json? model, {required bool known}) builder;

  @override
  State<ActiveModel> createState() => _ActiveModelState();
}

class _ActiveModelState extends State<ActiveModel> {
  Object? _question;
  Json? _model;
  bool _known = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final desktop = Desktop.of(context);
    final cloud = desktop.prefs.text('workMode') == 'cloud_api';
    // Saved word edits change the local hints. A recording can change which
    // protocol the core uses for a cloud service.
    final question = (desktop.prefs.json, cloud ? desktop.historyVersion : 0);
    if (question == _question) return;
    _question = question;
    _known = false;
    _model = null;
    unawaited(_ask(desktop.core, question));
  }

  Future<void> _ask(Core core, Object question) async {
    Json? model;
    try {
      model = await core.call('active_model') as Json?;
    } on CoreError {
      // Unknown is different from a model without vocabulary support.
      return;
    }
    if (!mounted || question != _question) return;
    setState(() {
      _model = model;
      _known = true;
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(_model, known: _known);
}
