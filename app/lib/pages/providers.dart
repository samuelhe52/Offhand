import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

import '../engines/service_section.dart';
import '../engines/services.dart';

class ProvidersPage extends StatelessWidget {
  const ProvidersPage({super.key});

  @override
  Widget build(BuildContext context) =>
      const SectionsView(children: [ServiceSection(ServiceKind.ai)]);
}
