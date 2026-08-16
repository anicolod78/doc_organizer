import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

import '../models/barcode_hit.dart';
import '../models/ocr_line.dart';
import '../models/page_filter.dart';
import '../models/page_kind.dart';
import '../models/scan_page.dart';
import '../models/scan_project.dart';
import '../services/barcode_service.dart';
import '../services/image_processor.dart';
import '../services/ocr_service.dart';
import '../services/pdf_service.dart';
import '../services/project_repository.dart';

/// Stato dell'applicazione: elenco progetti in memoria piu' le operazioni lunghe
/// (import scansioni, rielaborazione filtri, generazione PDF).
///
/// I metodi che possono fallire rilanciano l'eccezione dopo aver ripulito lo
/// stato di attesa: e' la schermata chiamante a decidere come informare
/// l'utente.
class ProjectsController extends ChangeNotifier {
  ProjectsController({
    required ProjectRepository repository,
    ImageProcessor processor = const ImageProcessor(),
    PdfService pdfService = const PdfService(),
    OcrService? ocrService,
    BarcodeService? barcodeService,
  })  : _repository = repository,
        _processor = processor,
        _pdfService = pdfService,
        _ocrService = ocrService ?? MlKitOcrService(),
        _barcodeService = barcodeService ?? MlKitBarcodeService();

  final ProjectRepository _repository;
  final ImageProcessor _processor;
  final PdfService _pdfService;
  final OcrService _ocrService;
  final BarcodeService _barcodeService;

  List<ScanProject> _projects = const [];
  bool _loading = true;
  String? _busyMessage;
  String? _lastServiceError;

  List<ScanProject> get projects => List.unmodifiable(_projects);

  bool get loading => _loading;

  /// Descrizione dell'operazione in corso, `null` se non c'e' nulla in corso.
  String? get busyMessage => _busyMessage;

  /// Ultimo errore di OCR o rilevamento codici.
  ///
  /// Questi due passaggi non fanno fallire l'acquisizione, ma restare in
  /// silenzio significherebbe lasciare l'utente davanti a una pagina senza testo
  /// e senza codici, senza sapere perche'. Viene azzerato all'inizio di ogni
  /// operazione che li usa.
  String? get lastServiceError => _lastServiceError;

  ScanProject? projectById(String id) {
    for (final project in _projects) {
      if (project.id == id) return project;
    }
    return null;
  }

  File processedFile(String projectId, ScanPage page) =>
      _repository.processedFile(projectId, page);

  Future<void> load() async {
    _loading = true;
    notifyListeners();
    try {
      _projects = await _repository.loadProjects();
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  Future<ScanProject> createProject(String title) async {
    final project = await _repository.createProject(title.trim());
    _projects = [project, ..._projects];
    notifyListeners();
    return project;
  }

  Future<void> renameProject(String projectId, String title) async {
    final project = _requireProject(projectId);
    await _persist(project.copyWith(title: title.trim()));
  }

  Future<void> deleteProject(String projectId) async {
    await _repository.deleteProject(projectId);
    _projects = _projects.where((project) => project.id != projectId).toList();
    notifyListeners();
  }

  /// Copia nel progetto le immagini restituite dallo scanner e le elabora una
  /// per una, aggiornando il messaggio di avanzamento.
  ///
  /// Restituisce il numero di pagine effettivamente aggiunte: una pagina che non
  /// si riesce a elaborare viene scartata invece di interrompere l'import.
  Future<int> addScans(
    String projectId,
    List<String> sourcePaths, {
    PageFilter filter = PageFilter.enhanced,
  }) async {
    final project = _requireProject(projectId);
    final pages = [...project.pages];
    _lastServiceError = null;
    var imported = 0;

    try {
      for (var index = 0; index < sourcePaths.length; index++) {
        final position = 'pagina ${index + 1} di ${sourcePaths.length}';
        _setBusy('Elaborazione $position...');
        final pageId = _repository.newId();
        final originalName = await _repository.importOriginal(
          projectId: projectId,
          pageId: pageId,
          sourcePath: sourcePaths[index],
        );
        var page = ScanPage(
          id: pageId,
          originalName: originalName,
          processedName: '${pageId}_v1.jpg',
          filter: filter,
          sharpen: false,
          rotation: 0,
          renderVersion: 1,
          createdAt: DateTime.now(),
        );
        try {
          final result = await _render(projectId, page);
          page = page.copyWith(width: result.width, height: result.height);
        } on Object {
          await _repository.deletePageFiles(projectId, page);
          continue;
        }
        _setBusy('Riconoscimento testo $position...');
        page = page.copyWith(
          textLines: await _recognize(projectId, page),
          barcodes: await _detectBarcodes(projectId, page),
        );
        pages.add(page);
        imported++;
      }
      await _persist(project.copyWith(pages: pages));
    } finally {
      _clearBusy();
    }
    return imported;
  }

  /// Ripete il rilevamento dei codici su tutte le pagine di documento.
  ///
  /// Serve alle pagine acquisite prima che la funzionalita' esistesse - che non
  /// hanno alcun dato sui codici e che [addScans] non tocchera' mai piu' - e come
  /// secondo tentativo quando il rilevamento non era disponibile.
  ///
  /// Restituisce quanti codici sono stati trovati in tutto e quanti di questi
  /// sono ancora da estrarre: sono due numeri diversi e vanno riferiti entrambi,
  /// altrimenti un progetto con tutti i codici gia' estratti sembra un progetto
  /// senza codici.
  Future<BarcodeDetectionOutcome> redetectBarcodes(String projectId) async {
    final project = _requireProject(projectId);
    final pages = [...project.pages];
    _lastServiceError = null;
    var found = 0;
    var pending = 0;

    try {
      for (var index = 0; index < pages.length; index++) {
        var page = pages[index];
        if (page.kind != PageKind.document) continue;

        _setBusy('Rilevamento codici pagina ${index + 1} di ${pages.length}...');
        // Le pagine piu' vecchie non hanno le dimensioni salvate: si rigenera il
        // file elaborato (stesso nome, stessa versione) per ricavarle.
        if (page.width <= 0 || page.height <= 0) {
          try {
            final result = await _render(projectId, page);
            page = page.copyWith(width: result.width, height: result.height);
          } on Object {
            continue;
          }
        }

        final hits = _syncExtracted(
          pages,
          page,
          await _detectBarcodes(projectId, page),
        );
        pages[index] = page.copyWith(barcodes: hits);
        found += hits.length;
        pending += hits.where((hit) => !hit.extracted).length;
      }
      await _persist(project.copyWith(pages: pages));
      return BarcodeDetectionOutcome(found: found, pending: pending);
    } finally {
      _clearBusy();
    }
  }

  /// Crea una pagina dedicata per i codici rilevati e non ancora estratti.
  ///
  /// Ogni pagina del codice viene inserita subito dopo la pagina da cui e' stata
  /// ritagliata, cosi' il codice resta accanto al documento a cui appartiene.
  /// Con [pageId] si limita l'estrazione a una pagina, con [hitIndex] a un
  /// singolo codice di quella pagina.
  ///
  /// Restituisce il numero di pagine create.
  Future<int> extractBarcodes(
    String projectId, {
    String? pageId,
    int? hitIndex,
  }) async {
    final project = _requireProject(projectId);
    final pages = [...project.pages];
    var created = 0;

    _setBusy('Estrazione dei codici...');
    try {
      // Si scorre dal fondo: inserendo dopo la pagina corrente, gli indici delle
      // pagine ancora da esaminare non si spostano.
      for (var index = pages.length - 1; index >= 0; index--) {
        final source = pages[index];
        // Le pagine dei codici sono esse stesse un codice: estrarle di nuovo
        // creerebbe un ciclo di ritagli.
        if (source.kind != PageKind.document) continue;
        if (pageId != null && source.id != pageId) continue;

        final hits = [...source.barcodes];
        final extracted = <ScanPage>[];
        for (var hit = 0; hit < hits.length; hit++) {
          if (hits[hit].extracted) continue;
          if (hitIndex != null && hit != hitIndex) continue;
          try {
            extracted.add(await _createBarcodePage(projectId, source, hits[hit]));
            hits[hit] = hits[hit].copyWith(extracted: true);
          } on Object {
            continue;
          }
        }
        if (extracted.isEmpty) continue;

        pages[index] = source.copyWith(barcodes: hits);
        pages.insertAll(index + 1, extracted);
        created += extracted.length;
      }

      if (created > 0) {
        await _persist(project.copyWith(pages: pages));
      }
      return created;
    } finally {
      _clearBusy();
    }
  }

  /// Esegue l'OCR su una singola pagina e restituisce il numero di righe
  /// riconosciute.
  Future<int> recognizePageText(String projectId, String pageId) async {
    final project = _requireProject(projectId);
    final index = project.pages.indexWhere((page) => page.id == pageId);
    if (index < 0) return 0;

    var page = project.pages[index];
    _setBusy('Riconoscimento testo...');
    try {
      if (page.width <= 0 || page.height <= 0) {
        final result = await _render(projectId, page);
        page = page.copyWith(width: result.width, height: result.height);
      }
      final lines = await _recognize(projectId, page);
      final pages = [...project.pages]
        ..[index] = page.copyWith(textLines: lines);
      await _persist(project.copyWith(pages: pages));
      return lines.length;
    } finally {
      _clearBusy();
    }
  }

  /// Riesegue l'OCR sulle pagine che non hanno ancora un livello di testo, per
  /// esempio perche' il modello di ML Kit non era ancora disponibile.
  ///
  /// Restituisce il numero di pagine per cui e' stato trovato del testo.
  Future<int> recognizeMissingText(String projectId) async {
    final project = _requireProject(projectId);
    final pages = [...project.pages];
    var recognized = 0;

    try {
      for (var index = 0; index < pages.length; index++) {
        var page = pages[index];
        if (page.textLines.isNotEmpty) continue;

        _setBusy('Riconoscimento testo pagina ${index + 1} di ${pages.length}...');
        // Le pagine acquisite prima dell'introduzione dell'OCR non hanno le
        // dimensioni salvate: si rigenera il file elaborato (stesso nome, stessa
        // versione) per ricavarle.
        if (page.width <= 0 || page.height <= 0) {
          try {
            final result = await _render(projectId, page);
            page = page.copyWith(width: result.width, height: result.height);
          } on Object {
            continue;
          }
        }

        final lines = await _recognize(projectId, page);
        pages[index] = page.copyWith(textLines: lines);
        if (lines.isNotEmpty) recognized++;
      }
      await _persist(project.copyWith(pages: pages));
    } finally {
      _clearBusy();
    }
    return recognized;
  }

  /// Cambia filtro, nitidezza o rotazione e rigenera il file elaborato.
  Future<void> updatePage(
    String projectId,
    String pageId, {
    PageFilter? filter,
    bool? sharpen,
    int? rotationDelta,
  }) async {
    final project = _requireProject(projectId);
    final index = project.pages.indexWhere((page) => page.id == pageId);
    if (index < 0) return;

    final current = project.pages[index];
    final version = current.renderVersion + 1;
    final updated = current.copyWith(
      filter: filter,
      sharpen: sharpen,
      rotation: rotationDelta == null
          ? null
          : (current.rotation + rotationDelta) % 4,
      renderVersion: version,
      processedName: '${current.id}_v$version.jpg',
    );

    _setBusy('Applico le modifiche...');
    try {
      final result = await _render(projectId, updated);
      await _repository.pruneProcessedFiles(projectId, updated);
      // La rotazione cambia la geometria dell'immagine, quindi i riquadri del
      // testo precedente non sono piu' validi: si riconosce di nuovo.
      var reprocessed = updated.copyWith(
        width: result.width,
        height: result.height,
      );
      _setBusy('Riconoscimento testo...');
      reprocessed = reprocessed.copyWith(
        textLines: await _recognize(projectId, reprocessed),
        barcodes: _syncExtracted(
          project.pages,
          current,
          await _detectBarcodes(projectId, reprocessed),
        ),
      );
      final pages = [...project.pages]..[index] = reprocessed;
      await _persist(project.copyWith(pages: pages));
    } finally {
      _clearBusy();
    }
  }

  Future<void> deletePage(String projectId, String pageId) async {
    final project = _requireProject(projectId);
    final index = project.pages.indexWhere((page) => page.id == pageId);
    if (index < 0) return;
    final pages = [...project.pages];
    final removed = pages.removeAt(index);
    _releaseBarcode(pages, removed);
    await _persist(project.copyWith(pages: pages));
    await _repository.deletePageFiles(projectId, removed);
  }

  /// Rimette tra i codici da estrarre quello della pagina [removed].
  ///
  /// Eliminare la pagina di un codice deve poter essere disfatto riestraendolo:
  /// il contrassegno "estratto" descrive l'esistenza di quella pagina, quindi
  /// quando la pagina non c'e' piu' va spento.
  void _releaseBarcode(List<ScanPage> pages, ScanPage removed) {
    if (removed.kind != PageKind.barcode) return;
    final sourceId = removed.sourcePageId;
    final key = removed.sourceBarcodeKey;
    if (sourceId == null || key == null) return;

    final sourceIndex = pages.indexWhere((page) => page.id == sourceId);
    if (sourceIndex < 0) return;

    final source = pages[sourceIndex];
    pages[sourceIndex] = source.copyWith(
      barcodes: [
        for (final hit in source.barcodes)
          hit.key == key ? hit.copyWith(extracted: false) : hit,
      ],
    );
  }

  /// Riordina le pagine dopo un drag&drop.
  ///
  /// [newIndex] arriva nella convenzione di `ReorderableListView`, cioe'
  /// calcolato prima della rimozione dell'elemento trascinato.
  Future<void> reorderPages(
    String projectId,
    int oldIndex,
    int newIndex,
  ) async {
    final project = _requireProject(projectId);
    final pages = [...project.pages];
    final target = newIndex > oldIndex ? newIndex - 1 : newIndex;
    if (oldIndex == target) return;
    pages.insert(target, pages.removeAt(oldIndex));
    await _persist(project.copyWith(pages: pages));
  }

  /// Genera il PDF A4 verticale del progetto e lo salva in `exports`.
  Future<PdfExport> exportPdf(String projectId) async {
    final project = _requireProject(projectId);
    if (project.pages.isEmpty) {
      throw StateError('Il progetto non contiene pagine');
    }

    _setBusy('Genero il PDF...');
    try {
      final bytes = await _pdfService.build(
        PdfRequest(
          title: project.title,
          pages: project.pages
              .map(
                (page) => PdfPageSpec(
                  imagePath: _repository.processedFile(projectId, page).path,
                  textLines: page.textLines,
                  // Un codice non deve occupare tutto il foglio, e resta nel
                  // verso in cui si legge.
                  fillFraction: page.kind == PageKind.barcode ? 0.6 : 1,
                  allowRotation: page.kind != PageKind.barcode,
                ),
              )
              .toList(),
        ),
      );
      final file = await _repository.exportTarget(_pdfFileName(project));
      await file.writeAsBytes(bytes, flush: true);
      return PdfExport(
        file: file,
        bytes: bytes,
        searchable: project.pages.any((page) => page.textLines.isNotEmpty),
      );
    } finally {
      _clearBusy();
    }
  }

  Future<ProcessResult> _render(String projectId, ScanPage page) =>
      _processor.run(
        ProcessRequest(
          sourcePath: _repository.originalFile(projectId, page).path,
          targetPath: _repository.processedFile(projectId, page).path,
          filter: page.filter,
          sharpen: page.sharpen,
          rotation: page.rotation,
          jpegQuality: page.kind == PageKind.barcode
              ? ImageProcessor.highJpegQuality
              : 88,
        ),
      );

  /// Ritaglia il codice dalla pagina di origine e ne fa una pagina a se'.
  ///
  /// Il ritaglio parte dal file elaborato, lo stesso su cui il codice e' stato
  /// rilevato: i riquadri sono in quelle coordinate e non serve rimappare
  /// rotazione e ridimensionamento.
  Future<ScanPage> _createBarcodePage(
    String projectId,
    ScanPage source,
    BarcodeHit hit,
  ) async {
    final pageId = _repository.newId();
    final originalName = '${pageId}_orig.jpg';

    await _processor.crop(
      CropRequest(
        sourcePath: _repository.processedFile(projectId, source).path,
        targetPath: _repository.pageFile(projectId, originalName).path,
        left: hit.left,
        top: hit.top,
        width: hit.width,
        height: hit.height,
      ),
    );

    var page = ScanPage(
      id: pageId,
      originalName: originalName,
      processedName: '${pageId}_v1.jpg',
      // Nessun filtro: su un codice ogni elaborazione e' un rischio inutile.
      filter: PageFilter.original,
      sharpen: false,
      rotation: 0,
      renderVersion: 1,
      createdAt: DateTime.now(),
      kind: PageKind.barcode,
      sourcePageId: source.id,
      sourceBarcodeKey: hit.key,
    );

    final result = await _render(projectId, page);
    page = page.copyWith(width: result.width, height: result.height);

    // Il contenuto decodificato diventa testo invisibile: il codice di
    // prenotazione si puo' cercare nel PDF anche se e' stampato solo come
    // simbolo.
    if (hit.value.isNotEmpty) {
      page = page.copyWith(
        textLines: [
          OcrLine(
            text: hit.value,
            left: 0.02,
            top: 0.9,
            width: 0.96,
            height: 0.08,
          ),
        ],
      );
    }
    return page;
  }

  /// Rilevamento "best effort" dei codici, solo sulle pagine di documento.
  Future<List<BarcodeHit>> _detectBarcodes(
    String projectId,
    ScanPage page,
  ) async {
    if (page.kind != PageKind.document) return const [];
    try {
      return await _barcodeService.detect(
        imagePath: _repository.processedFile(projectId, page).path,
        imageWidth: page.width,
        imageHeight: page.height,
      );
    } on Object catch (error) {
      _recordServiceError('Rilevamento codici non riuscito: $error');
      return const [];
    }
  }

  void _recordServiceError(String message) {
    _lastServiceError = message;
    debugPrint('[doc_organizer] $message');
  }

  /// Ricalcola il contrassegno "estratto" guardando le pagine che esistono
  /// davvero.
  ///
  /// Il contrassegno e' una comodita', non la verita': la verita' e' se nel
  /// progetto c'e' una pagina che rappresenta quel codice. Derivarlo a ogni
  /// rilevamento ripara ogni disallineamento, compreso quello dei progetti
  /// creati prima che le pagine dei codici portassero il legame con l'origine.
  ///
  /// Per quelle pagine piu' vecchie il legame non c'e', e si ricade sul
  /// contenuto: il valore del codice e' scritto nel loro livello di testo.
  static List<BarcodeHit> _syncExtracted(
    List<ScanPage> pages,
    ScanPage source,
    List<BarcodeHit> hits,
  ) {
    final coveredKeys = <String>{};
    final coveredValues = <String>{};

    for (final page in pages) {
      if (page.kind != PageKind.barcode) continue;
      // Una pagina senza legame puo' appartenere a qualsiasi origine, quindi si
      // considera comunque; una con legame solo alla propria.
      if (page.sourcePageId != null && page.sourcePageId != source.id) continue;

      final key = page.sourceBarcodeKey;
      if (key != null) {
        coveredKeys.add(key);
        continue;
      }
      for (final line in page.textLines) {
        coveredValues.add(line.text);
      }
    }

    return [
      for (final hit in hits)
        hit.copyWith(
          extracted: coveredKeys.contains(hit.key) ||
              (hit.value.isNotEmpty && coveredValues.contains(hit.value)),
        ),
    ];
  }

  /// OCR "best effort": un errore lascia la pagina senza livello di testo invece
  /// di far fallire l'intera acquisizione, ma viene registrato.
  Future<List<OcrLine>> _recognize(String projectId, ScanPage page) async {
    try {
      return await _ocrService.recognize(
        imagePath: _repository.processedFile(projectId, page).path,
        imageWidth: page.width,
        imageHeight: page.height,
      );
    } on Object catch (error) {
      _recordServiceError('Riconoscimento testo non riuscito: $error');
      return const [];
    }
  }

  /// Salva su disco e riporta il progetto in testa all'elenco: l'ordinamento
  /// visibile e' per data di ultima modifica.
  Future<void> _persist(ScanProject project) async {
    final updated = project.copyWith(updatedAt: DateTime.now());
    await _repository.save(updated);
    _projects = [
      updated,
      ..._projects.where((item) => item.id != updated.id),
    ];
    notifyListeners();
  }

  ScanProject _requireProject(String projectId) {
    final project = projectById(projectId);
    if (project == null) {
      throw StateError('Progetto $projectId non trovato');
    }
    return project;
  }

  void _setBusy(String message) {
    _busyMessage = message;
    notifyListeners();
  }

  void _clearBusy() {
    _busyMessage = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _ocrService.dispose();
    _barcodeService.dispose();
    super.dispose();
  }

  static String _pdfFileName(ScanProject project) {
    final slug = project.title
        .replaceAll(RegExp(r'[^\w\s-]'), '')
        .trim()
        .replaceAll(RegExp(r'\s+'), '_');
    final stamp = DateFormat('yyyyMMdd_HHmm').format(DateTime.now());
    return '${slug.isEmpty ? 'scansione' : slug}_$stamp.pdf';
  }
}

/// Esito di [ProjectsController.redetectBarcodes].
@immutable
class BarcodeDetectionOutcome {
  const BarcodeDetectionOutcome({required this.found, required this.pending});

  /// Codici presenti nel progetto dopo il rilevamento.
  final int found;

  /// Quanti di questi non hanno ancora una pagina dedicata.
  final int pending;

  /// Vero quando i codici ci sono ma sono tutti gia' diventati pagine.
  bool get allExtracted => found > 0 && pending == 0;
}

/// Risultato di [ProjectsController.exportPdf]: il file salvato e i byte, che
/// servono comunque all'anteprima di stampa.
@immutable
class PdfExport {
  const PdfExport({
    required this.file,
    required this.bytes,
    required this.searchable,
  });

  final File file;
  final Uint8List bytes;

  /// Vero se almeno una pagina ha un livello di testo ricercabile.
  final bool searchable;
}
