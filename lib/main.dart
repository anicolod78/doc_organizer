import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'services/project_repository.dart';
import 'state/projects_controller.dart';
import 'ui/projects_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final repository = ProjectRepository();
  await repository.init();
  final controller = ProjectsController(repository: repository);
  // Non attesa: la lista mostra il proprio indicatore di caricamento.
  controller.load();

  runApp(
    ChangeNotifierProvider<ProjectsController>.value(
      value: controller,
      child: const DocOrganizerApp(),
    ),
  );
}

class DocOrganizerApp extends StatelessWidget {
  const DocOrganizerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Doc Organizer',
      debugShowCheckedModeBanner: false,
      locale: const Locale('it'),
      supportedLocales: const [Locale('it'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF00695C)),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF00695C),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const ProjectsPage(),
    );
  }
}
