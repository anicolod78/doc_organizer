import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/page_kind.dart';
import '../models/scan_page.dart';
import '../models/scan_project.dart';
import '../services/scanner_service.dart';
import '../state/projects_controller.dart';
import 'page_editor_page.dart';
import 'pdf_preview_page.dart';
import 'widgets/busy_overlay.dart';
import 'widgets/page_thumbnail.dart';
import 'widgets/title_dialog.dart';

/// Contenuto di un progetto: acquisizione, riordino drag&drop, export PDF.
class ProjectDetailPage extends StatefulWidget {
  const ProjectDetailPage({super.key, required this.projectId});

  final String projectId;

  @override
  State<ProjectDetailPage> createState() => _ProjectDetailPageState();
}

class _ProjectDetailPageState extends State<ProjectDetailPage> {
  static const ScannerService _scanner = ScannerService();

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<ProjectsController>();
    final project = controller.projectById(widget.projectId);

    if (project == null) {
      return const Scaffold(
        body: Center(child: Text('Progetto non disponibile')),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(project.title, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Genera PDF',
            icon: const Icon(Icons.picture_as_pdf_outlined),
            onPressed: () => _exportPdf(project),
          ),
          PopupMenuButton<_ProjectMenu>(
            onSelected: (action) => _handleMenu(action, project),
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: _ProjectMenu.detectBarcodes,
                child: ListTile(
                  leading: Icon(Icons.qr_code_scanner),
                  title: Text('Cerca codici nelle pagine'),
                ),
              ),
              PopupMenuItem(
                value: _ProjectMenu.extractBarcodes,
                child: ListTile(
                  leading: Icon(Icons.qr_code_2),
                  title: Text('Estrai i codici rilevati'),
                ),
              ),
              PopupMenuItem(
                value: _ProjectMenu.recognizeText,
                child: ListTile(
                  leading: Icon(Icons.text_snippet_outlined),
                  title: Text('Riconosci testo mancante'),
                ),
              ),
              PopupMenuItem(
                value: _ProjectMenu.rename,
                child: ListTile(
                  leading: Icon(Icons.edit_outlined),
                  title: Text('Rinomina progetto'),
                ),
              ),
              PopupMenuItem(
                value: _ProjectMenu.delete,
                child: ListTile(
                  leading: Icon(Icons.delete_outline),
                  title: Text('Elimina progetto'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: BusyOverlay(
        message: controller.busyMessage,
        child: project.pages.isEmpty
            ? const _EmptyPages()
            : _PageList(project: project),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _scanPages(ScannerSource.camera),
                  icon: const Icon(Icons.document_scanner_outlined),
                  label: const Text('Scansiona'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _scanPages(ScannerSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Da galleria'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Avvia lo scanner nativo e importa le pagine acquisite.
  Future<void> _scanPages(ScannerSource source) async {
    final controller = context.read<ProjectsController>();

    List<String>? sourcePaths;
    try {
      sourcePaths = await _scanner.scan(source: source);
    } on CunningDocumentScannerException catch (error) {
      _showMessage(
        error.code == 'permission_denied'
            ? 'Permesso fotocamera negato: consentilo nelle impostazioni.'
            : 'Scansione non riuscita: ${error.message}',
      );
      return;
    }
    // null significa che l'utente ha annullato: nessun messaggio da mostrare.
    if (sourcePaths == null || sourcePaths.isEmpty) return;

    try {
      final imported = await controller.addScans(widget.projectId, sourcePaths);
      if (imported < sourcePaths.length) {
        _showMessage(
          imported == 0
              ? 'Nessuna pagina aggiunta: immagini non elaborabili.'
              : 'Aggiunte $imported pagine su ${sourcePaths.length}.',
        );
      } else if (controller.lastServiceError != null) {
        // Testo e codici sono "best effort", ma l'utente deve sapere che sono
        // mancati e perche'.
        _showMessage(controller.lastServiceError!);
      }
    } on Object catch (error) {
      _showMessage('Import non riuscito: $error');
    } finally {
      // La cache del plugin puo' crescere molto: si svuota comunque, ma un suo
      // errore non deve nascondere il risultato dell'import.
      try {
        await _scanner.cleanCache();
      } on Object {
        // ignorato di proposito
      }
    }

    await _proposeBarcodeExtraction();
  }

  /// Se le pagine appena acquisite contengono codici, propone di estrarli.
  Future<void> _proposeBarcodeExtraction() async {
    if (!mounted) return;
    final controller = context.read<ProjectsController>();
    final project = controller.projectById(widget.projectId);
    if (project == null) return;

    final pending = [
      for (final page in project.pages) ...page.pendingBarcodes,
    ];
    if (pending.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          pending.length == 1 ? 'Codice rilevato' : 'Codici rilevati',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Vuoi aggiungerli come pagine separate, ingrandite e pronte da '
              'far leggere?',
            ),
            const SizedBox(height: 12),
            for (final hit in pending.take(5))
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  hit.value.isEmpty
                      ? hit.format
                      : '${hit.format} · ${hit.shortValue}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (pending.length > 5)
              Text(
                'e altri ${pending.length - 5}...',
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Non ora'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Estrai'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final created = await controller.extractBarcodes(widget.projectId);
    _showMessage(
      created == 0
          ? 'Non e\' stato possibile estrarre i codici.'
          : created == 1
              ? 'Aggiunta 1 pagina con il codice.'
              : 'Aggiunte $created pagine con i codici.',
    );
  }

  Future<void> _exportPdf(ScanProject project) async {
    if (project.pages.isEmpty) {
      _showMessage('Aggiungi almeno una pagina prima di generare il PDF.');
      return;
    }
    final controller = context.read<ProjectsController>();
    final navigator = Navigator.of(context);
    try {
      final export = await controller.exportPdf(project.id);
      if (!navigator.mounted) return;
      navigator.push(
        MaterialPageRoute<void>(
          builder: (context) => PdfPreviewPage(
            title: project.title,
            bytes: export.bytes,
            file: export.file,
            searchable: export.searchable,
          ),
        ),
      );
    } on Object catch (error) {
      _showMessage('Generazione PDF non riuscita: $error');
    }
  }

  Future<void> _handleMenu(_ProjectMenu action, ScanProject project) async {
    final controller = context.read<ProjectsController>();
    final navigator = Navigator.of(context);

    switch (action) {
      case _ProjectMenu.detectBarcodes:
        final outcome = await controller.redetectBarcodes(project.id);
        final error = controller.lastServiceError;
        if (error != null) {
          _showMessage(error);
        } else if (outcome.found == 0) {
          _showMessage(
            'Nessun codice trovato nelle ${project.pages.length} pagine.',
          );
        } else if (outcome.allExtracted) {
          // Distinzione che conta: i codici ci sono, hanno gia' la loro pagina.
          _showMessage(
            outcome.found == 1
                ? 'Trovato 1 codice, ha gia\' la sua pagina.'
                : 'Trovati ${outcome.found} codici, hanno gia\' la loro pagina.',
          );
        } else {
          await _proposeBarcodeExtraction();
        }
        return;
      case _ProjectMenu.extractBarcodes:
        final pending = project.pages
            .expand((page) => page.pendingBarcodes)
            .length;
        if (pending == 0) {
          final already = project.pages
              .expand((page) => page.barcodes)
              .length;
          _showMessage(
            already == 0
                ? 'Nessun codice rilevato: prova "Cerca codici nelle pagine".'
                : 'I codici rilevati ($already) sono gia\' stati estratti.',
          );
          return;
        }
        final created = await controller.extractBarcodes(project.id);
        _showMessage(
          created == 0
              ? 'Non e\' stato possibile estrarre i codici.'
              : 'Aggiunte $created pagine su $pending codici.',
        );
        return;
      case _ProjectMenu.recognizeText:
        final missing =
            project.pages.where((page) => page.textLines.isEmpty).length;
        if (missing == 0) {
          _showMessage('Tutte le pagine hanno gia\' il testo riconosciuto.');
          return;
        }
        final recognized = await controller.recognizeMissingText(project.id);
        _showMessage(
          recognized == 0
              ? 'Nessun testo riconosciuto nelle $missing pagine mancanti.'
              : 'Testo riconosciuto in $recognized pagine su $missing.',
        );
        return;
      case _ProjectMenu.rename:
        final title = await promptProjectTitle(
          context,
          heading: 'Rinomina progetto',
          actionLabel: 'Salva',
          initialValue: project.title,
        );
        if (title == null) return;
        await controller.renameProject(project.id, title);
        return;
      case _ProjectMenu.delete:
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Eliminare il progetto?'),
            content: Text(
              '"${project.title}" e le sue ${project.pages.length} pagine '
              'verranno eliminati definitivamente.',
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
        if (confirmed != true) return;
        await controller.deleteProject(project.id);
        if (navigator.mounted) navigator.pop();
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

enum _ProjectMenu {
  detectBarcodes,
  extractBarcodes,
  recognizeText,
  rename,
  delete,
}

/// Lista riordinabile: l'ordine mostrato e' l'ordine delle pagine nel PDF.
class _PageList extends StatelessWidget {
  const _PageList({required this.project});

  final ScanProject project;

  @override
  Widget build(BuildContext context) {
    final controller = context.read<ProjectsController>();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              Icon(
                Icons.swap_vert,
                size: 18,
                color: Theme.of(context).colorScheme.outline,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Trascina le pagine per riordinarle',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ReorderableListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            itemCount: project.pages.length,
            buildDefaultDragHandles: false,
            onReorder: (oldIndex, newIndex) =>
                controller.reorderPages(project.id, oldIndex, newIndex),
            itemBuilder: (context, index) {
              final page = project.pages[index];
              return _PageTile(
                key: ValueKey(page.id),
                projectId: project.id,
                page: page,
                index: index,
                file: controller.processedFile(project.id, page),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _PageTile extends StatelessWidget {
  const _PageTile({
    super.key,
    required this.projectId,
    required this.page,
    required this.index,
    required this.file,
  });

  final String projectId;
  final ScanPage page;
  final int index;
  final File file;

  @override
  Widget build(BuildContext context) {
    final isBarcode = page.kind == PageKind.barcode;
    final pendingCodes = page.pendingBarcodes.length;
    final extractedCodes = page.barcodes.length - pendingCodes;
    final details = [
      if (isBarcode) 'codice estratto' else page.filter.label,
      if (page.sharpen) 'nitidezza',
      if (page.rotation != 0) 'ruotata ${page.rotation * 90}°',
      if (page.isLandscape && !isBarcode) 'orizzontale',
      if (page.textLines.isNotEmpty && !isBarcode)
        'testo ${page.textLines.length} righe',
      if (pendingCodes == 1)
        '1 codice da estrarre'
      else if (pendingCodes > 1)
        '$pendingCodes codici da estrarre',
      // Anche i codici gia' estratti vanno mostrati, altrimenti la pagina sembra
      // non averne mai avuti.
      if (extractedCodes == 1)
        '1 codice estratto'
      else if (extractedCodes > 1)
        '$extractedCodes codici estratti',
    ].join(' · ');

    // Il ritardo sulla pressione lunga lascia funzionare il tap e lo scroll.
    return ReorderableDelayedDragStartListener(
      index: index,
      child: Card(
        margin: const EdgeInsets.symmetric(vertical: 4),
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          leading: PageThumbnail(file: file),
          title: Row(
            children: [
              Text('Pagina ${index + 1}'),
              if (isBarcode) ...[
                const SizedBox(width: 6),
                Icon(
                  Icons.qr_code_2,
                  size: 18,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ] else if (page.barcodes.isNotEmpty) ...[
                const SizedBox(width: 6),
                Icon(
                  Icons.qr_code_scanner,
                  size: 18,
                  color: pendingCodes > 0
                      ? Theme.of(context).colorScheme.tertiary
                      : Theme.of(context).colorScheme.outline,
                ),
              ],
            ],
          ),
          subtitle: Text(details),
          trailing: ReorderableDragStartListener(
            index: index,
            child: const Padding(
              padding: EdgeInsets.all(8),
              child: Icon(Icons.drag_handle),
            ),
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (context) => PageEditorPage(
                projectId: projectId,
                pageId: page.id,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyPages extends StatelessWidget {
  const _EmptyPages();

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 64, 32, 32),
      child: Column(
        children: [
          Icon(
            Icons.add_a_photo_outlined,
            size: 64,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 24),
          Text(
            'Nessuna pagina',
            textAlign: TextAlign.center,
            style: textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(
            'Inquadra il documento: i bordi vengono rilevati automaticamente, '
            'con ritaglio e correzione della prospettiva.',
            textAlign: TextAlign.center,
            style: textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}
