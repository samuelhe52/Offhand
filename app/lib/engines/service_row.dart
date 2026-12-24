import 'package:flutter/widgets.dart';

import '../desktop.dart';
import '../rows.dart';
import 'services.dart';

/// Which AI service does one job, when it is not the usual one.
class ServiceRow extends StatelessWidget {
  const ServiceRow(this.name, {super.key, required this.title, this.usual});

  /// The setting that holds the service's ID, or nothing for the usual one.
  final String name;
  final String title;

  /// What the usual one is called.
  final String? usual;

  @override
  Widget build(BuildContext context) {
    final desktop = Desktop.of(context);
    final Desktop(:l) = desktop;
    final services = desktop.services(ServiceKind.ai);
    final chosen = desktop.prefs.text(name);
    final service = services.where((row) => row['id'] == chosen).firstOrNull;
    final gone = chosen.isNotEmpty && service == null;
    final problem = gone
        ? l('voiceActions.model.missing')
        : service == null
        ? ''
        : desktop.missing(service);
    return OptionsRow(
      title: title,
      subtitle: problem,
      problem: true,
      options: [
        ('', usual ?? l('voiceActions.model.followCurrent')),
        if (gone) (chosen, l('settings.contextAware.modelMissingOption')),
        for (final row in services)
          if (row == service || desktop.missing(row).isEmpty)
            ('${row['id']}', desktop.nameOf(ServiceKind.ai, row)),
      ],
      value: chosen,
      onChanged: (id) => desktop.save({name: id}),
    );
  }
}
