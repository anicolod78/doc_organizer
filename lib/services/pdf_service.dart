import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/ocr_line.dart';

/// Una pagina del PDF: l'immagine da incorporare e il testo riconosciuto.
@immutable
class PdfPageSpec {
  const PdfPageSpec({
    required this.imagePath,
    this.textLines = const [],
    this.fillFraction = 1,
    this.allowRotation = true,
  });

  final String imagePath;

  /// Righe OCR con coordinate normalizzate sull'immagine di [imagePath].
  final List<OcrLine> textLines;

  /// Quanta parte dell'area utile occupare, da 0 a 1.
  ///
  /// Le scansioni usano tutto il foglio; la pagina dedicata a un codice a barre
  /// no, perche' un QR alto venti centimetri non serve a nessuno.
  final double fillFraction;

  /// Consente la rotazione automatica se l'immagine e' orizzontale. Si disattiva
  /// per i codici, che restano nel verso in cui si leggono.
  final bool allowRotation;
}

/// Parametri della generazione PDF, spediti a un isolate.
@immutable
class PdfRequest {
  const PdfRequest({
    required this.title,
    required this.pages,
    this.marginMillimeters = 8,
    this.rotateLandscape = true,
    this.compress = true,
  });

  final String title;

  /// Pagine nell'ordine deciso dall'utente.
  final List<PdfPageSpec> pages;

  /// Margine di sicurezza: quasi nessuna stampante arriva al bordo del foglio.
  final double marginMillimeters;

  /// Ruota di 90° le immagini orizzontali per riempire il foglio verticale.
  final bool rotateLandscape;

  /// Disattivata nei test per poter ispezionare il flusso di contenuto del PDF.
  final bool compress;
}

/// Un solo PDF A4 verticale con una pagina per immagine.
class PdfService {
  const PdfService();

  Future<Uint8List> build(PdfRequest request) => compute(_buildPdf, request);
}

/// Posizionamento dell'immagine dentro l'area utile del foglio.
///
/// [width] e [height] sono le dimensioni di disegno dell'immagine **non**
/// ruotata; quando [rotated] e' vero il chiamante applica una rotazione di 90°,
/// quindi sul foglio i due valori risultano scambiati.
@immutable
class PageImageLayout {
  const PageImageLayout({
    required this.width,
    required this.height,
    required this.rotated,
  });

  /// Adatta un'immagine [imageWidth] x [imageHeight] all'area
  /// [boxWidth] x [boxHeight] mantenendo le proporzioni.
  ///
  /// Un'immagine orizzontale su un foglio verticale viene ruotata: e' la
  /// differenza tra usare mezzo foglio e usarlo tutto. La rotazione si applica
  /// solo quando conviene davvero, cioe' quando anche l'area di destinazione ha
  /// l'orientamento opposto.
  factory PageImageLayout.fit({
    required double imageWidth,
    required double imageHeight,
    required double boxWidth,
    required double boxHeight,
    bool allowRotation = true,
  }) {
    if (imageWidth <= 0 || imageHeight <= 0) {
      return PageImageLayout(
        width: boxWidth,
        height: boxHeight,
        rotated: false,
      );
    }

    final rotated = allowRotation &&
        imageWidth > imageHeight &&
        boxHeight > boxWidth;

    // Da ruotata l'immagine occupa (imageHeight x imageWidth) sul foglio, per
    // cui i lati del box vanno confrontati a incrocio.
    final scale = rotated
        ? math.min(boxWidth / imageHeight, boxHeight / imageWidth)
        : math.min(boxWidth / imageWidth, boxHeight / imageHeight);

    return PageImageLayout(
      width: imageWidth * scale,
      height: imageHeight * scale,
      rotated: rotated,
    );
  }

  final double width;
  final double height;
  final bool rotated;
}

Future<Uint8List> _buildPdf(PdfRequest request) async {
  final document = pw.Document(
    title: request.title,
    creator: 'Doc Organizer',
    compress: request.compress,
  );
  const format = PdfPageFormat.a4;
  final margin = request.marginMillimeters * PdfPageFormat.mm;
  final boxWidth = format.width - 2 * margin;
  final boxHeight = format.height - 2 * margin;

  for (final spec in request.pages) {
    final file = File(spec.imagePath);
    if (!file.existsSync()) continue;

    // MemoryImage riconosce il JPEG e lo incorpora cosi' com'e', senza
    // ricodificarlo: nessuna perdita di qualita' e nessun costo di decodifica.
    final image = pw.MemoryImage(file.readAsBytesSync());
    final imageWidth = image.width;
    final imageHeight = image.height;

    // Senza dimensioni non si puo' ne' decidere la rotazione ne' posizionare il
    // testo: si ricade su un semplice adattamento al foglio.
    if (imageWidth == null || imageHeight == null) {
      document.addPage(
        pw.Page(
          pageFormat: format,
          margin: pw.EdgeInsets.all(margin),
          build: (context) => pw.Center(
            child: pw.Image(image, fit: pw.BoxFit.contain),
          ),
        ),
      );
      continue;
    }

    final fill = spec.fillFraction.clamp(0.05, 1.0);
    final layout = PageImageLayout.fit(
      imageWidth: imageWidth.toDouble(),
      imageHeight: imageHeight.toDouble(),
      boxWidth: boxWidth * fill,
      boxHeight: boxHeight * fill,
      allowRotation: request.rotateLandscape && spec.allowRotation,
    );

    document.addPage(
      pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.all(margin),
        build: (context) {
          // Immagine e testo stanno nello stesso Stack, in coordinate
          // dell'immagine: la rotazione si applica una volta sola all'insieme e
          // il livello di testo resta allineato senza calcoli aggiuntivi.
          final pw.Widget content = pw.SizedBox(
            width: layout.width,
            height: layout.height,
            child: pw.Stack(
              children: [
                pw.Positioned(
                  left: 0,
                  top: 0,
                  child: pw.SizedBox(
                    width: layout.width,
                    height: layout.height,
                    child: pw.Image(image, fit: pw.BoxFit.fill),
                  ),
                ),
                for (final line in spec.textLines)
                  ?_invisibleText(line, layout),
              ],
            ),
          );

          return pw.Center(
            child: layout.rotated
                ? pw.Transform.rotateBox(
                    angle: math.pi / 2,
                    unconstrained: true,
                    child: content,
                  )
                : content,
          );
        },
      ),
    );
  }

  return document.save();
}

/// Testo invisibile sovrapposto alla riga riconosciuta: rende il PDF
/// ricercabile e selezionabile senza alterare l'aspetto della scansione.
///
/// `BoxFit.fill` deforma il testo fino a coprire esattamente il riquadro
/// dell'OCR, cosi' la selezione segue le parole dell'immagine.
pw.Widget? _invisibleText(OcrLine line, PageImageLayout layout) {
  final text = _latin1Only(line.text);
  if (text.isEmpty) return null;

  final width = line.width * layout.width;
  final height = line.height * layout.height;
  // Sotto il mezzo punto il riquadro non e' piu' selezionabile e il testo
  // deformato darebbe soltanto rumore nel flusso di contenuto.
  if (width < 0.5 || height < 0.5) return null;

  return pw.Positioned(
    left: line.left * layout.width,
    top: line.top * layout.height,
    child: pw.SizedBox(
      width: width,
      height: height,
      child: pw.FittedBox(
        fit: pw.BoxFit.fill,
        child: pw.Text(
          text,
          maxLines: 1,
          softWrap: false,
          style: pw.TextStyle(
            fontSize: 12,
            renderingMode: PdfTextRenderingMode.invisible,
          ),
        ),
      ),
    ),
  );
}

/// I font base del PDF (Helvetica) coprono solo Latin-1 e lanciano un'eccezione
/// sui caratteri fuori intervallo. Latin-1 contiene tutte le accentate
/// italiane; il resto diventa spazio, che al massimo spezza una parola nella
/// ricerca ma non compromette il documento.
String _latin1Only(String value) {
  final buffer = StringBuffer();
  for (final rune in value.runes) {
    buffer.writeCharCode(rune >= 0x20 && rune <= 0xFF ? rune : 0x20);
  }
  return buffer.toString().trim();
}
