import 'dart:async';

import 'package:flutter/widgets.dart';

import '../core.dart';
import '../desktop.dart';

/// The cloud speech model in use, or null for a local one. `known` is false
/// until the core has answered.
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
    // A recording can change which protocol the core uses for a service.
    final question = cloud
        ? ('${desktop.speechService}', desktop.historyVersion)
        : 'local';
    if (question == _question) return;
    _question = question;
    if (cloud) {
      unawaited(_ask(desktop.core, question));
    } else {
      _model = null;
      _known = true;
    }
  }

  Future<void> _ask(Core core, Object question) async {
    Json? model;
    try {
      model = await core.call('active_model') as Json?;
    } catch (_) {
      // The page says that the details did not load.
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
