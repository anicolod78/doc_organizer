import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/scan_project.dart';
import '../state/projects_controller.dart';
import 'project_detail_page.dart';
import 'widgets/busy_overlay.dart';
import 'widgets/title_dialog.dart';

/// Elenco dei progetti, ordinati dall'ultimo modificato.
class ProjectsPage extends StatelessWidget {
  const ProjectsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<ProjectsController>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Progetti di scansione'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _createProject(context),
        icon: const Icon(Icons.create_new_folder_outlined),
        label: const Text('Nuovo progetto'),
      ),
      body: BusyOverlay(
        message: controller.busyMessage,
        child: RefreshIndicator(
          onRefresh: controller.load,
          child: _body(context, controller),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, ProjectsController controller) {
    if (controller.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (controller.projects.isEmpty) {
      return const _EmptyProjects();
    }
    return ListView.builder(
      padding: const EdgeInsets.only(top: 8, bottom: 96),
      itemCount: controller.projects.length,
      itemBuilder: (context, index) => _ProjectTile(
        project: controller.projects[index],
      ),
    );
  }

  Future<void> _createProject(BuildContext context) async {
    final title = await promptProjectTitle(
      context,
      heading: 'Nuovo progetto',
      actionLabel: 'Crea',
    );
    if (title == null || !context.mounted) return;

    final controller = context.read<ProjectsController>();
    final navigator = Navigator.of(context);
    final project = await controller.createProject(title);
    if (!navigator.mounted) return;
    navigator.push(
      MaterialPageRoute<void>(
        builder: (context) => ProjectDetailPage(projectId: project.id),
      ),
    );
  }
}

class _ProjectTile extends StatelessWidget {
  const _ProjectTile({required this.project});

  final ScanProject project;

  @override
  Widget build(BuildContext context) {
    final pageCount = project.pages.length;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: ListTile(
        leading: CircleAvatar(
          child: Text(
            '$pageCount',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        title: Text(project.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          '${pageCount == 1 ? '1 pagina' : '$pageCount pagine'} · '
          '${DateFormat('d MMM yyyy, HH:mm', 'it').format(project.updatedAt)}',
        ),
        trailing: PopupMenuButton<_ProjectAction>(
          onSelected: (action) => _handle(context, action),
          itemBuilder: (context) => const [
            PopupMenuItem(
              value: _ProjectAction.rename,
              child: ListTile(
                leading: Icon(Icons.edit_outlined),
                title: Text('Rinomina'),
              ),
            ),
            PopupMenuItem(
              value: _ProjectAction.delete,
              child: ListTile(
                leading: Icon(Icons.delete_outline),
                title: Text('Elimina'),
              ),
            ),
          ],
        ),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (context) => ProjectDetailPage(projectId: project.id),
          ),
        ),
      ),
    );
  }

  Future<void> _handle(BuildContext context, _ProjectAction action) async {
    final controller = context.read<ProjectsController>();
    switch (action) {
      case _ProjectAction.rename:
        final title = await promptProjectTitle(
          context,
          heading: 'Rinomina progetto',
          actionLabel: 'Salva',
          initialValue: project.title,
        );
        if (title == null) return;
        await controller.renameProject(project.id, title);
        return;
      case _ProjectAction.delete:
        final confirmed = await _confirmDelete(context);
        if (confirmed != true) return;
        await controller.deleteProject(project.id);
    }
  }

  Future<bool?> _confirmDelete(BuildContext context) => showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Eliminare il progetto?'),
          content: Text(
            'Il progetto "${project.title}" e tutte le sue pagine verranno '
            'eliminati definitivamente.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Annulla'),
            ),
            FilledButton.tonal(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Elimina'),
            ),
          ],
        ),
      );
}

enum _ProjectAction { rename, delete }

class _EmptyProjects extends StatelessWidget {
  const _EmptyProjects();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(32, 96, 32, 32),
      children: [
        Icon(
          Icons.document_scanner_outlined,
          size: 72,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(height: 24),
        Text(
          'Nessun progetto',
          textAlign: TextAlign.center,
          style: textTheme.titleLarge,
        ),
        const SizedBox(height: 8),
        Text(
          'Crea un progetto, scansiona le pagine e generane un unico PDF A4 '
          'pronto per la stampa.',
          textAlign: TextAlign.center,
          style: textTheme.bodyMedium,
        ),
      ],
    );
  }
}
