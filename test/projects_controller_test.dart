import 'dart:convert';
import 'dart:io';

import 'package:doc_organizer/models/barcode_hit.dart';
import 'package:doc_organizer/models/ocr_line.dart';
import 'package:doc_organizer/models/page_filter.dart';
import 'package:doc_organizer/models/page_kind.dart';
import 'package:doc_organizer/services/barcode_service.dart';
import 'package:doc_organizer/services/image_processor.dart';
import 'package:doc_organizer/services/ocr_service.dart';
import 'package:doc_organizer/services/pdf_service.dart';
import 'package:doc_organizer/services/project_repository.dart';
import 'package:doc_organizer/state/projects_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';

/// Immagine sintetica che simula la foto di un foglio: sfondo chiaro con alcune
/// righe scure, cosi' anche la soglia adattiva del filtro B/N ha qualcosa da
/// separare.
String _writeFakeScan(
  Directory dir,
  String name, {
  int width = 600,
  int height = 800,
}) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(235, 233, 228));
  for (var y = height ~/ 8; y < height - height ~/ 8; y += 40) {
    img.fillRect(
      image,
      x1: width ~/ 8,
      y1: y,
      x2: width - width ~/ 8,
      y2: y + 12,
      color: img.ColorRgb8(30, 30, 30),
    );
  }
  final file = File(p.join(dir.path, name))
    ..writeAsBytesSync(img.encodeJpg(image, quality: 90));
  return file.path;
}

/// Sorgente a un solo canale, come un PNG in scala di grigi scelto dalla
/// galleria: e' il caso in cui i canali mancanti valgono zero e l'immagine
/// finirebbe rossa se non venisse normalizzata a RGB.
String _writeGrayscaleSource(Directory dir, String name) {
  final image = img.Image(width: 400, height: 600, numChannels: 1);
  img.fill(image, color: img.ColorUint8.rgb(230, 230, 230));
  img.fillRect(image, x1: 50, y1: 100, x2: 350, y2: 140,
      color: img.ColorUint8.rgb(20, 20, 20));
  final file = File(p.join(dir.path, name))
    ..writeAsBytesSync(img.encodePng(image));
  return file.path;
}

/// Verifica che il file sia neutro: su ogni pixel i tre canali devono
/// coincidere. Con un solo canale valorizzato l'immagine apparirebbe rossa.
///
/// Se [binary] e' vero controlla anche che i valori siano quasi tutti agli
/// estremi, come si aspetta da un bianco e nero.
void _expectNeutralColors(File file, {bool binary = false}) {
  final decoded = img.decodeImage(file.readAsBytesSync())!;
  var samples = 0;
  var extremes = 0;
  for (var y = 0; y < decoded.height; y += 7) {
    for (var x = 0; x < decoded.width; x += 7) {
      final pixel = decoded.getPixel(x, y);
      expect(
        pixel.g,
        closeTo(pixel.r, 2),
        reason: 'canale verde diverso dal rosso in ($x,$y)',
      );
      expect(
        pixel.b,
        closeTo(pixel.r, 2),
        reason: 'canale blu diverso dal rosso in ($x,$y)',
      );
      samples++;
      if (pixel.r < 40 || pixel.r > 215) extremes++;
    }
  }
  if (binary) {
    // La compressione JPEG crea sfumature sui bordi del testo: si controlla la
    // proporzione, non l'assenza totale di valori intermedi.
    expect(extremes / samples, greaterThan(0.95));
  }
}

/// Rilevatore di codici finto: restituisce sempre lo stesso riquadro.
class _FakeBarcodeService implements BarcodeService {
  const _FakeBarcodeService(this.hits);

  final List<BarcodeHit> hits;

  @override
  Future<List<BarcodeHit>> detect({
    required String imagePath,
    required int imageWidth,
    required int imageHeight,
  }) async =>
      hits;

  @override
  Future<void> dispose() async {}
}

/// Rilevatore che fallisce, come quando ML Kit non e' disponibile.
class _FailingBarcodeService implements BarcodeService {
  const _FailingBarcodeService();

  @override
  Future<List<BarcodeHit>> detect({
    required String imagePath,
    required int imageWidth,
    required int imageHeight,
  }) async =>
      throw StateError('modello non disponibile');

  @override
  Future<void> dispose() async {}
}

/// OCR finto: i canali di piattaforma di ML Kit non esistono nei test.
class _FakeOcrService implements OcrService {
  const _FakeOcrService(this.lines);

  final List<OcrLine> lines;

  @override
  Future<List<OcrLine>> recognize({
    required String imagePath,
    required int imageWidth,
    required int imageHeight,
  }) async =>
      lines;

  @override
  Future<void> dispose() async {}
}

void main() {
  group('ProjectsController', () {
    late Directory workDir;
    late ProjectsController controller;

    Future<ProjectsController> controllerWith(
      OcrService ocr, {
      BarcodeService barcodes = const NoBarcodeService(),
    }) async {
      final repository = ProjectRepository(baseDirectory: workDir);
      await repository.init();
      final created = ProjectsController(
        repository: repository,
        ocrService: ocr,
        barcodeService: barcodes,
      );
      await created.load();
      return created;
    }

    setUp(() async {
      workDir = await Directory.systemTemp.createTemp('doc_organizer_test');
      controller = await controllerWith(const NoOcrService());
    });

    tearDown(() async {
      if (workDir.existsSync()) {
        workDir.deleteSync(recursive: true);
      }
    });

    test('import di una scansione: elaborazione e persistenza', () async {
      final project = await controller.createProject('Contratto');
      final source = _writeFakeScan(workDir, 'scan.jpg');

      final imported = await controller.addScans(project.id, [source]);

      expect(imported, 1);
      final stored = controller.projectById(project.id)!;
      expect(stored.pages, hasLength(1));
      final page = stored.pages.first;
      expect(controller.processedFile(project.id, page).existsSync(), isTrue);
      // Le dimensioni del file elaborato servono a OCR e rotazione automatica.
      expect(page.width, 600);
      expect(page.height, 800);
      expect(controller.busyMessage, isNull);
    });

    test('il riordino segue la convenzione di ReorderableListView', () async {
      final project = await controller.createProject('Fatture');
      await controller.addScans(project.id, [
        _writeFakeScan(workDir, 'a.jpg'),
        _writeFakeScan(workDir, 'b.jpg'),
        _writeFakeScan(workDir, 'c.jpg'),
      ]);

      final before =
          controller.projectById(project.id)!.pages.map((e) => e.id).toList();

      // Trascinare la prima pagina in fondo: newIndex e' calcolato prima della
      // rimozione, quindi vale 3 e non 2.
      await controller.reorderPages(project.id, 0, 3);

      final after =
          controller.projectById(project.id)!.pages.map((e) => e.id).toList();
      expect(after, [before[1], before[2], before[0]]);
    });

    test('cambiare filtro rigenera il file e cancella la versione precedente',
        () async {
      final project = await controller.createProject('Documento');
      await controller.addScans(project.id, [_writeFakeScan(workDir, 'd.jpg')]);

      final original = controller.projectById(project.id)!.pages.first;
      final originalFile = controller.processedFile(project.id, original);

      await controller.updatePage(
        project.id,
        original.id,
        filter: PageFilter.blackWhite,
      );

      final updated = controller.projectById(project.id)!.pages.first;
      expect(updated.filter, PageFilter.blackWhite);
      expect(updated.processedName, isNot(original.processedName));
      expect(controller.processedFile(project.id, updated).existsSync(), isTrue);
      expect(originalFile.existsSync(), isFalse);
    });

    test('il filtro B/N produce un\'immagine neutra, non colorata', () async {
      final project = await controller.createProject('Bianco e nero');
      await controller.addScans(project.id, [_writeFakeScan(workDir, 'bn.jpg')]);

      final page = controller.projectById(project.id)!.pages.first;
      await controller.updatePage(
        project.id,
        page.id,
        filter: PageFilter.blackWhite,
      );

      final updated = controller.projectById(project.id)!.pages.first;
      _expectNeutralColors(
        controller.processedFile(project.id, updated),
        binary: true,
      );
    });

    test('una sorgente a un solo canale non diventa colorata', () async {
      final project = await controller.createProject('Sorgente grigia');
      await controller.addScans(
        project.id,
        [_writeGrayscaleSource(workDir, 'gray.png')],
      );

      final page = controller.projectById(project.id)!.pages.first;
      // Il filtro predefinito e' "Migliora": su una sorgente a un canale
      // l'immagine finirebbe rossa se non venisse normalizzata a RGB.
      expect(page.filter, PageFilter.enhanced);
      _expectNeutralColors(controller.processedFile(project.id, page));

      for (final filter in PageFilter.values) {
        await controller.updatePage(project.id, page.id, filter: filter);
        final updated = controller.projectById(project.id)!.pages.first;
        _expectNeutralColors(controller.processedFile(project.id, updated));
      }
    });

    test('la rotazione scambia le dimensioni del file elaborato', () async {
      final project = await controller.createProject('Ruotata');
      await controller.addScans(project.id, [_writeFakeScan(workDir, 'r.jpg')]);

      final page = controller.projectById(project.id)!.pages.first;
      await controller.updatePage(project.id, page.id, rotationDelta: 1);

      final rotated = controller.projectById(project.id)!.pages.first;
      expect(rotated.rotation, 1);
      expect(rotated.width, 800);
      expect(rotated.height, 600);
      expect(rotated.isLandscape, isTrue);
    });

    test('export PDF: un file A4 con una pagina per scansione', () async {
      final project = await controller.createProject('Da stampare');
      await controller.addScans(project.id, [
        _writeFakeScan(workDir, 'p1.jpg'),
        _writeFakeScan(workDir, 'p2.jpg'),
      ]);

      final export = await controller.exportPdf(project.id);

      expect(export.file.existsSync(), isTrue);
      expect(String.fromCharCodes(export.bytes.take(5)), '%PDF-');
      expect(export.bytes.length, greaterThan(1000));
      expect(export.searchable, isFalse);
    });

    test('il progetto sopravvive a un ricaricamento da disco', () async {
      final project = await controller.createProject('Persistenza');
      await controller.addScans(project.id, [_writeFakeScan(workDir, 'e.jpg')]);

      await controller.load();

      final reloaded = controller.projectById(project.id);
      expect(reloaded, isNotNull);
      expect(reloaded!.title, 'Persistenza');
      expect(reloaded.pages, hasLength(1));
    });

    test('il testo riconosciuto viene salvato e rende il PDF ricercabile',
        () async {
      final ocrController = await controllerWith(
        const _FakeOcrService([
          OcrLine(
            text: 'Contratto di prova',
            left: 0.1,
            top: 0.2,
            width: 0.6,
            height: 0.03,
          ),
        ]),
      );
      final project = await ocrController.createProject('Con testo');
      await ocrController.addScans(project.id, [
        _writeFakeScan(workDir, 'ocr.jpg'),
      ]);

      final page = ocrController.projectById(project.id)!.pages.first;
      expect(page.textLines, hasLength(1));
      expect(page.textLines.first.text, 'Contratto di prova');

      // Il livello di testo deve sopravvivere al salvataggio su disco.
      await ocrController.load();
      expect(
        ocrController.projectById(project.id)!.pages.first.textLines,
        hasLength(1),
      );

      final export = await ocrController.exportPdf(project.id);
      expect(export.searchable, isTrue);
    });

    test('un codice rilevato diventa una pagina dopo quella di origine',
        () async {
      final barcodeController = await controllerWith(
        const NoOcrService(),
        barcodes: const _FakeBarcodeService([
          BarcodeHit(
            format: 'QR Code',
            value: 'PRENOTAZIONE-4821',
            left: 0.55,
            top: 0.1,
            width: 0.3,
            height: 0.22,
          ),
        ]),
      );
      final project = await barcodeController.createProject('Biglietto');
      await barcodeController.addScans(project.id, [
        _writeFakeScan(workDir, 'ticket1.jpg'),
        _writeFakeScan(workDir, 'ticket2.jpg'),
      ]);

      var stored = barcodeController.projectById(project.id)!;
      expect(stored.pages, hasLength(2));
      expect(stored.pages.first.barcodes, hasLength(1));
      expect(stored.pages.first.pendingBarcodes, hasLength(1));

      final firstId = stored.pages.first.id;
      final secondId = stored.pages[1].id;
      final created = await barcodeController.extractBarcodes(project.id);

      expect(created, 2);
      stored = barcodeController.projectById(project.id)!;
      // Ogni codice va subito dopo la pagina da cui e' stato ritagliato.
      expect(stored.pages.map((page) => page.id).take(1), [firstId]);
      expect(stored.pages[1].kind, PageKind.barcode);
      expect(stored.pages[2].id, secondId);
      expect(stored.pages[3].kind, PageKind.barcode);

      final barcodePage = stored.pages[1];
      expect(
        barcodeController.processedFile(project.id, barcodePage).existsSync(),
        isTrue,
      );
      // Il contenuto decodificato resta cercabile nel PDF.
      expect(barcodePage.textLines.single.text, 'PRENOTAZIONE-4821');
      // Una pagina di codice non deve a sua volta proporre estrazioni.
      expect(barcodePage.barcodes, isEmpty);
      // Il codice risulta estratto e non viene riproposto.
      expect(stored.pages.first.pendingBarcodes, isEmpty);
      expect(await barcodeController.extractBarcodes(project.id), 0);
    });

    test('un rilevamento fallito viene segnalato, non ignorato', () async {
      final failing = await controllerWith(
        const NoOcrService(),
        barcodes: const _FailingBarcodeService(),
      );
      final project = await failing.createProject('Con errore');

      final imported = await failing.addScans(project.id, [
        _writeFakeScan(workDir, 'fail.jpg'),
      ]);

      // L'acquisizione va a buon fine comunque...
      expect(imported, 1);
      expect(failing.projectById(project.id)!.pages.first.barcodes, isEmpty);
      // ...ma l'errore resta disponibile per la UI.
      expect(failing.lastServiceError, contains('Rilevamento codici'));
      expect(failing.lastServiceError, contains('modello non disponibile'));
    });

    test('redetectBarcodes analizza pagine acquisite senza rilevamento',
        () async {
      // Pagine importate quando il rilevamento non esisteva: nessun codice.
      final project = await controller.createProject('Pagine vecchie');
      await controller.addScans(project.id, [
        _writeFakeScan(workDir, 'old1.jpg'),
        _writeFakeScan(workDir, 'old2.jpg'),
      ]);
      expect(
        controller.projectById(project.id)!.pages.every(
              (page) => page.barcodes.isEmpty,
            ),
        isTrue,
      );

      final withBarcodes = await controllerWith(
        const NoOcrService(),
        barcodes: const _FakeBarcodeService([
          BarcodeHit(
            format: 'QR Code',
            value: 'RITROVATO',
            left: 0.2,
            top: 0.2,
            width: 0.3,
            height: 0.3,
          ),
        ]),
      );

      final outcome = await withBarcodes.redetectBarcodes(project.id);

      expect(outcome.found, 2);
      expect(outcome.pending, 2);
      expect(withBarcodes.lastServiceError, isNull);
      expect(
        withBarcodes.projectById(project.id)!.pages.first.barcodes.single.value,
        'RITROVATO',
      );
    });

    test('eliminando la pagina del codice, il codice torna estraibile',
        () async {
      final barcodeController = await controllerWith(
        const NoOcrService(),
        barcodes: const _FakeBarcodeService([
          BarcodeHit(
            format: 'QR Code',
            value: 'RIPESCABILE',
            left: 0.3,
            top: 0.3,
            width: 0.3,
            height: 0.3,
          ),
        ]),
      );
      final project = await barcodeController.createProject('Ripensamento');
      await barcodeController.addScans(project.id, [
        _writeFakeScan(workDir, 'again.jpg'),
      ]);
      expect(await barcodeController.extractBarcodes(project.id), 1);

      final barcodePage =
          barcodeController.projectById(project.id)!.pages[1];
      expect(barcodePage.kind, PageKind.barcode);
      expect(barcodePage.sourceBarcodeKey, 'QR Code|RIPESCABILE');

      await barcodeController.deletePage(project.id, barcodePage.id);

      final stored = barcodeController.projectById(project.id)!;
      expect(stored.pages, hasLength(1));
      // Il codice non ha piu' una pagina: deve tornare tra quelli da estrarre.
      expect(stored.pages.first.pendingBarcodes, hasLength(1));
      expect(await barcodeController.extractBarcodes(project.id), 1);
    });

    test('il rilevamento ripara i contrassegni dei progetti piu\' vecchi',
        () async {
      final barcodeController = await controllerWith(
        const NoOcrService(),
        barcodes: const _FakeBarcodeService([
          BarcodeHit(
            format: 'QR Code',
            value: 'SENZA-LEGAME',
            left: 0.3,
            top: 0.3,
            width: 0.3,
            height: 0.3,
          ),
        ]),
      );
      final project = await barcodeController.createProject('Vecchio');
      await barcodeController.addScans(project.id, [
        _writeFakeScan(workDir, 'legacy.jpg'),
      ]);
      await barcodeController.extractBarcodes(project.id);

      // Si riscrive il progetto come lo scriveva la versione precedente, senza
      // il legame tra pagina del codice e pagina di origine, e senza la pagina
      // del codice: e' lo stato in cui il contrassegno restava acceso per sempre.
      final metadata = File(
        p.join(workDir.path, 'projects', project.id, 'project.json'),
      );
      final json = jsonDecode(await metadata.readAsString())
          as Map<String, dynamic>;
      final pages = json['pages'] as List<dynamic>;
      pages.removeWhere((page) => (page as Map)['kind'] == 'barcode');
      for (final page in pages) {
        (page as Map<String, dynamic>).remove('sourcePageId');
        page.remove('sourceBarcodeKey');
      }
      await metadata.writeAsString(jsonEncode(json));
      await barcodeController.load();

      final stale = barcodeController.projectById(project.id)!.pages.first;
      expect(stale.barcodes.single.extracted, isTrue, reason: 'stato di partenza');

      final outcome = await barcodeController.redetectBarcodes(project.id);

      expect(outcome.found, 1);
      expect(outcome.pending, 1);
    });

    test('cercare i codici quando sono gia\' estratti li conta comunque',
        () async {
      final barcodeController = await controllerWith(
        const NoOcrService(),
        barcodes: const _FakeBarcodeService([
          BarcodeHit(
            format: 'QR Code',
            value: 'GIA-ESTRATTO',
            left: 0.3,
            top: 0.3,
            width: 0.3,
            height: 0.3,
          ),
        ]),
      );
      final project = await barcodeController.createProject('Estratto');
      await barcodeController.addScans(project.id, [
        _writeFakeScan(workDir, 'done.jpg'),
      ]);
      expect(await barcodeController.extractBarcodes(project.id), 1);

      final outcome = await barcodeController.redetectBarcodes(project.id);

      // Il codice c'e' ancora e viene ritrovato: dire "nessun codice trovato"
      // sarebbe falso. Non e' pendente, ma e' presente.
      expect(outcome.found, 1);
      expect(outcome.pending, 0);
      expect(outcome.allExtracted, isTrue);
    });

    test('la rielaborazione non riporta indietro i codici gia\' estratti',
        () async {
      final barcodeController = await controllerWith(
        const NoOcrService(),
        barcodes: const _FakeBarcodeService([
          BarcodeHit(
            format: 'EAN-13',
            value: '9788804707272',
            left: 0.1,
            top: 0.6,
            width: 0.5,
            height: 0.15,
          ),
        ]),
      );
      final project = await barcodeController.createProject('Libro');
      await barcodeController.addScans(project.id, [
        _writeFakeScan(workDir, 'book.jpg'),
      ]);
      await barcodeController.extractBarcodes(project.id);

      final source = barcodeController.projectById(project.id)!.pages.first;
      await barcodeController.updatePage(
        project.id,
        source.id,
        rotationDelta: 1,
      );

      final reprocessed =
          barcodeController.projectById(project.id)!.pages.first;
      expect(reprocessed.barcodes, hasLength(1));
      expect(reprocessed.pendingBarcodes, isEmpty);
    });

    test('recognizeMissingText riempie solo le pagine senza testo', () async {
      final project = await controller.createProject('Da riconoscere');
      await controller.addScans(project.id, [_writeFakeScan(workDir, 'm.jpg')]);
      expect(controller.projectById(project.id)!.pages.first.textLines, isEmpty);

      final ocrController = await controllerWith(
        const _FakeOcrService([
          OcrLine(
            text: 'Recuperato',
            left: 0,
            top: 0,
            width: 0.5,
            height: 0.05,
          ),
        ]),
      );

      final recognized = await ocrController.recognizeMissingText(project.id);

      expect(recognized, 1);
      expect(
        ocrController.projectById(project.id)!.pages.first.textLines.first.text,
        'Recuperato',
      );
    });
  });

  group('PageImageLayout', () {
    // Area utile di un A4 verticale con margine di 8 mm.
    final margin = 8 * PdfPageFormat.mm;
    final boxWidth = PdfPageFormat.a4.width - 2 * margin;
    final boxHeight = PdfPageFormat.a4.height - 2 * margin;

    test('una pagina orizzontale viene ruotata e riempie il foglio', () {
      final rotated = PageImageLayout.fit(
        imageWidth: 2600,
        imageHeight: 1800,
        boxWidth: boxWidth,
        boxHeight: boxHeight,
      );
      final notRotated = PageImageLayout.fit(
        imageWidth: 2600,
        imageHeight: 1800,
        boxWidth: boxWidth,
        boxHeight: boxHeight,
        allowRotation: false,
      );

      expect(rotated.rotated, isTrue);
      // Il senso della rotazione: molta piu' area utile sullo stesso foglio.
      final rotatedArea = rotated.width * rotated.height;
      final plainArea = notRotated.width * notRotated.height;
      expect(rotatedArea, greaterThan(plainArea * 1.9));

      // Ruotata, i lati dell'immagine si scambiano rispetto al foglio.
      expect(rotated.height, lessThanOrEqualTo(boxWidth + 0.01));
      expect(rotated.width, lessThanOrEqualTo(boxHeight + 0.01));
      // Un lato deve toccare il bordo dell'area utile.
      expect(rotated.height, closeTo(boxWidth, 0.01));
      // Proporzioni invariate.
      expect(rotated.width / rotated.height, closeTo(2600 / 1800, 0.001));
    });

    test('una pagina verticale non viene ruotata', () {
      final layout = PageImageLayout.fit(
        imageWidth: 1800,
        imageHeight: 2600,
        boxWidth: boxWidth,
        boxHeight: boxHeight,
      );

      expect(layout.rotated, isFalse);
      expect(layout.width, closeTo(boxWidth, 0.01));
      expect(layout.height, lessThanOrEqualTo(boxHeight + 0.01));
      expect(layout.width / layout.height, closeTo(1800 / 2600, 0.001));
    });

    test('un\'immagine quadrata resta come e\'', () {
      final layout = PageImageLayout.fit(
        imageWidth: 2000,
        imageHeight: 2000,
        boxWidth: boxWidth,
        boxHeight: boxHeight,
      );

      expect(layout.rotated, isFalse);
      expect(layout.width, closeTo(boxWidth, 0.01));
      expect(layout.height, closeTo(boxWidth, 0.01));
    });

    test('la rotazione automatica si puo\' disattivare', () {
      final layout = PageImageLayout.fit(
        imageWidth: 2600,
        imageHeight: 1800,
        boxWidth: boxWidth,
        boxHeight: boxHeight,
        allowRotation: false,
      );

      expect(layout.rotated, isFalse);
      expect(layout.width, closeTo(boxWidth, 0.01));
    });
  });

  group('ImageProcessor.crop', () {
    late Directory workDir;

    setUp(() async {
      workDir = await Directory.systemTemp.createTemp('doc_organizer_crop');
    });

    tearDown(() {
      if (workDir.existsSync()) {
        workDir.deleteSync(recursive: true);
      }
    });

    /// Immagine bianca con un rettangolo blu in un punto noto.
    String writeMarked(String name) {
      final image = img.Image(width: 1000, height: 1000);
      img.fill(image, color: img.ColorRgb8(255, 255, 255));
      img.fillRect(image,
          x1: 500, y1: 100, x2: 799, y2: 399, color: img.ColorRgb8(0, 0, 255));
      final file = File(p.join(workDir.path, name))
        ..writeAsBytesSync(img.encodeJpg(image, quality: 100));
      return file.path;
    }

    test('ritaglia esattamente il riquadro richiesto', () async {
      final source = writeMarked('marked.jpg');
      final target = p.join(workDir.path, 'crop.jpg');

      final result = await const ImageProcessor().crop(
        CropRequest(
          sourcePath: source,
          targetPath: target,
          left: 0.5,
          top: 0.1,
          width: 0.3,
          height: 0.3,
          padding: 0,
        ),
      );

      // 300x300 px ingranditi al minimo previsto per la stampa.
      expect(result.width, result.height);
      expect(result.width, greaterThanOrEqualTo(ImageProcessor.minCropLongSide));

      final cropped = img.decodeImage(File(target).readAsBytesSync())!;
      final center = cropped.getPixel(cropped.width ~/ 2, cropped.height ~/ 2);
      expect(center.b, greaterThan(200), reason: 'il centro deve essere blu');
      expect(center.r, lessThan(60));
    });

    test('il margine attorno al codice allarga il ritaglio', () async {
      final source = writeMarked('marked2.jpg');
      final tight = p.join(workDir.path, 'tight.jpg');
      final padded = p.join(workDir.path, 'padded.jpg');

      final tightResult = await const ImageProcessor().crop(
        CropRequest(
          sourcePath: source,
          targetPath: tight,
          left: 0.5,
          top: 0.1,
          width: 0.3,
          height: 0.3,
          padding: 0,
        ),
      );
      final paddedResult = await const ImageProcessor().crop(
        CropRequest(
          sourcePath: source,
          targetPath: padded,
          left: 0.5,
          top: 0.1,
          width: 0.3,
          height: 0.3,
        ),
      );

      // Stesso fattore di ingrandimento, area piu' grande: la quiet zone c'e'.
      expect(paddedResult.width, greaterThan(tightResult.width));
    });
  });

  group('PdfService', () {
    late Directory workDir;

    setUp(() async {
      workDir = await Directory.systemTemp.createTemp('doc_organizer_pdf');
    });

    tearDown(() {
      if (workDir.existsSync()) {
        workDir.deleteSync(recursive: true);
      }
    });

    test('il livello di testo e\' invisibile ma presente nel PDF', () async {
      final imagePath = _writeFakeScan(workDir, 'page.jpg');

      final bytes = await const PdfService().build(
        PdfRequest(
          title: 'Con testo',
          // Senza compressione il flusso di contenuto e' leggibile e si puo'
          // verificare cosa e' stato realmente scritto nel PDF.
          compress: false,
          pages: [
            PdfPageSpec(
              imagePath: imagePath,
              textLines: [
                OcrLine(
                  text: 'Contratto di prova 2026',
                  left: 0.1,
                  top: 0.2,
                  width: 0.6,
                  height: 0.03,
                ),
              ],
            ),
          ],
        ),
      );

      final content = latin1.decode(bytes, allowInvalid: true);
      expect(content.startsWith('%PDF-'), isTrue);
      // Il testo viene scritto una parola per operatore, quindi si cercano le
      // singole parole e non l'intera riga.
      expect(content, contains('(Contratto)'));
      expect(content, contains('(prova)'));
      expect(content, contains('(2026)'));
      // "3 Tr" e' l'operatore PDF che rende il testo ne' riempito ne' bordato.
      expect(content, contains('3 Tr'));
    });

    test('una pagina orizzontale viene ruotata nel PDF', () async {
      final landscape = _writeFakeScan(
        workDir,
        'landscape.jpg',
        width: 2600,
        height: 1800,
      );
      final portrait = _writeFakeScan(
        workDir,
        'portrait.jpg',
        width: 1800,
        height: 2600,
      );

      Future<String> streamOf(String imagePath) async {
        final bytes = await const PdfService().build(
          PdfRequest(
            title: 'Orientamento',
            compress: false,
            pages: [PdfPageSpec(imagePath: imagePath)],
          ),
        );
        return latin1.decode(bytes, allowInvalid: true);
      }

      // "0 1 -1 0" e' la matrice di rotazione di 90° nel flusso di contenuto.
      expect(await streamOf(landscape), contains('0 1 -1 0'));
      expect(await streamOf(portrait), isNot(contains('0 1 -1 0')));

      // Il foglio resta A4 verticale in entrambi i casi.
      expect(await streamOf(landscape), contains('/MediaBox[0 0 595.27559 841.88976]'));
    });

    test('la pagina di un codice occupa meno foglio e non ruota', () async {
      final square = _writeFakeScan(workDir, 'code.jpg',
          width: 1200, height: 1200);
      final wide = _writeFakeScan(workDir, 'wide.jpg',
          width: 1600, height: 900);

      Future<String> streamOf(PdfPageSpec spec) async {
        final bytes = await const PdfService().build(
          PdfRequest(title: 'Codice', compress: false, pages: [spec]),
        );
        return latin1.decode(bytes, allowInvalid: true);
      }

      // Dimensione con cui l'immagine viene disegnata: "<w> 0 0 <h> 0 0 cm".
      double drawnWidth(String content) {
        final match = RegExp(r'q ([\d.]+) 0 0 [\d.]+ 0 0 cm /I')
            .firstMatch(content);
        return double.parse(match!.group(1)!);
      }

      final full = drawnWidth(await streamOf(PdfPageSpec(imagePath: square)));
      final reduced = drawnWidth(
        await streamOf(PdfPageSpec(imagePath: square, fillFraction: 0.6)),
      );
      expect(reduced / full, closeTo(0.6, 0.01));

      // Un codice orizzontale resta nel verso in cui si legge.
      expect(
        await streamOf(PdfPageSpec(imagePath: wide, allowRotation: false)),
        isNot(contains('0 1 -1 0')),
      );
      expect(
        await streamOf(PdfPageSpec(imagePath: wide)),
        contains('0 1 -1 0'),
      );
    });

    test('i caratteri non rappresentabili non fanno fallire il PDF', () async {
      final imagePath = _writeFakeScan(workDir, 'page2.jpg');

      final bytes = await const PdfService().build(
        PdfRequest(
          title: 'Caratteri',
          compress: false,
          pages: [
            PdfPageSpec(
              imagePath: imagePath,
              textLines: [
                OcrLine(
                  // Le accentate italiane sono in Latin-1, il glifo cinese no.
                  text: 'Società 中 2026',
                  left: 0.1,
                  top: 0.2,
                  width: 0.6,
                  height: 0.03,
                ),
              ],
            ),
          ],
        ),
      );

      final content = latin1.decode(bytes, allowInvalid: true);
      expect(content, contains('Societ'));
      expect(content, isNot(contains('中')));
    });
  });
}
