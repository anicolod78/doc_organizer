import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/barcode_hit.dart';
import '../models/page_filter.dart';
import '../state/projects_controller.dart';
import 'widgets/busy_overlay.dart';

/// Ritocco di una singola pagina: filtro, nitidezza, rotazione.
///
/// Ogni modifica rigenera il file elaborato partendo sempre dall'originale, per
/// cui i filtri non si sommano tra loro e sono tutti reversibili.
class PageEditorPage extends StatelessWidget {
  const PageEditorPage({
    super.key,
    required this.projectId,
    required this.pageId,
  });

  final String projectId;
  final String pageId;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<ProjectsController>();
    final project = controller.projectById(projectId);
    final index =
        project?.pages.indexWhere((item) => item.id == pageId) ?? -1;

    if (project == null || index < 0) {
      return const Scaffold(
        body: Center(child: Text('Pagina non disponibile')),
      );
    }

    final page = project.pages[index];
    final pageNumber = index + 1;
    final file = controller.processedFile(projectId, page);

    return Scaffold(
      appBar: AppBar(
        title: Text('Pagina $pageNumber'),
        actions: [
          IconButton(
            tooltip: 'Elimina pagina',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => _deletePage(context),
          ),
        ],
      ),
      body: BusyOverlay(
        message: controller.busyMessage,
        child: Column(
          children: [
            Expanded(
              child: ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: InteractiveViewer(
                  maxScale: 6,
                  child: Center(
                    child: Image.file(
                      file,
                      key: ValueKey(file.path),
                      fit: BoxFit.contain,
                      errorBuilder: (context, error, stackTrace) => const Center(
                        child: Text('Anteprima non disponibile'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final filter in PageFilter.values)
                          ChoiceChip(
                            label: Text(filter.label),
                            selected: page.filter == filter,
                            // Anche toccando il filtro gia' attivo la pagina
                            // viene rigenerata: e' il modo di rifare
                            // l'elaborazione senza cambiare impostazioni.
                            onSelected: (_) =>
                                context.read<ProjectsController>().updatePage(
                                      projectId,
                                      pageId,
                                      filter: filter,
                                    ),
                          ),
                      ],
                    ),
                    if (page.barcodes.isNotEmpty) ...[
                      const Divider(height: 12),
                      for (var index = 0; index < page.barcodes.length; index++)
                        _BarcodeRow(
                          hit: page.barcodes[index],
                          onExtract: () => _extractBarcode(context, index),
                        ),
                    ],
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Icon(
                          page.textLines.isEmpty
                              ? Icons.text_snippet_outlined
                              : Icons.text_snippet,
                          size: 18,
                          color: Theme.of(context).colorScheme.outline,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            page.textLines.isEmpty
                                ? 'Nessun testo riconosciuto'
                                : '${page.textLines.length} righe di testo '
                                    'ricercabili nel PDF',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        TextButton(
                          onPressed: () => _recognizeText(context),
                          child: Text(
                            page.textLines.isEmpty ? 'Riconosci' : 'Ripeti',
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Nitidezza'),
                            value: page.sharpen,
                            onChanged: (value) =>
                                context.read<ProjectsController>().updatePage(
                                      projectId,
                                      pageId,
                                      sharpen: value,
                                    ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Ruota a sinistra',
                          icon: const Icon(Icons.rotate_left),
                          onPressed: () =>
                              context.read<ProjectsController>().updatePage(
                                    projectId,
                                    pageId,
                                    rotationDelta: 3,
                                  ),
                        ),
                        IconButton(
                          tooltip: 'Ruota a destra',
                          icon: const Icon(Icons.rotate_right),
                          onPressed: () =>
                              context.read<ProjectsController>().updatePage(
                                    projectId,
                                    pageId,
                                    rotationDelta: 1,
                                  ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _extractBarcode(BuildContext context, int hitIndex) async {
    final controller = context.read<ProjectsController>();
    final messenger = ScaffoldMessenger.of(context);
    final created = await controller.extractBarcodes(
      projectId,
      pageId: pageId,
      hitIndex: hitIndex,
    );
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            created == 0
                ? 'Estrazione del codice non riuscita.'
                : 'Codice aggiunto come pagina subito dopo questa.',
          ),
        ),
      );
  }

  Future<void> _recognizeText(BuildContext context) async {
    final controller = context.read<ProjectsController>();
    final messenger = ScaffoldMessenger.of(context);
    final lines = await controller.recognizePageText(projectId, pageId);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            lines == 0
                ? 'Nessun testo riconosciuto in questa pagina.'
                : '$lines righe di testo riconosciute.',
          ),
        ),
      );
  }

  Future<void> _deletePage(BuildContext context) async {
    final controller = context.read<ProjectsController>();
    final navigator = Navigator.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Eliminare la pagina?'),
        content: const Text('La scansione verra\' eliminata dal progetto.'),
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
    if (confirmed != true) return;
    await controller.deletePage(projectId, pageId);
    if (navigator.mounted) navigator.pop();
  }
}

/// Un codice rilevato sulla pagina, con l'azione per estrarlo.
class _BarcodeRow extends StatelessWidget {
  const _BarcodeRow({required this.hit, required this.onExtract});

  final BarcodeHit hit;
  final VoidCallback onExtract;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Icon(Icons.qr_code_2, size: 18, color: colors.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              hit.value.isEmpty ? hit.format : '${hit.format} · ${hit.shortValue}',
              style: Theme.of(context).textTheme.bodySmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (hit.extracted)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                'estratto',
                style: Theme.of(context)
                    .textTheme
                    .labelSmall
                    ?.copyWith(color: colors.outline),
              ),
            )
          else
            TextButton(onPressed: onExtract, child: const Text('Estrai')),
        ],
      ),
    );
  }
}
