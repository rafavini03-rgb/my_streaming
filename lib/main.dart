import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'core/app.dart';
import 'ui/auth_pages.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const MeuStreaming());
  app.boot();
}

class MeuStreaming extends StatelessWidget {
  const MeuStreaming({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Meu Streaming',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        home: ListenableBuilder(
          listenable: app,
          builder: (_, _) => switch (app.stage) {
            Stage.starting => const Scaffold(body: Center(child: Brand(size: 56))),
            Stage.setup => const SetupPage(),
            Stage.login => const LoginPage(),
            Stage.verify => const VerifyPage(),
            Stage.waiting => const WaitingPage(),
            Stage.profiles => const ProfilesPage(),
            Stage.home => const Shell(),
          },
        ),
      );
}
