import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../models/ocr_line.dart';

/// Riconoscimento del testo di una pagina, usato per costruire il livello di
/// testo invisibile del PDF.
abstract interface class OcrService {
  /// Righe riconosciute in [imagePath], con coordinate normalizzate rispetto a
  /// [imageWidth] e [imageHeight].
  Future<List<OcrLine>> recognize({
    required String imagePath,
    required int imageWidth,
    required int imageHeight,
  });

  Future<void> dispose();
}

/// Implementazione con ML Kit Text Recognition (modello on-device, offline).
///
/// Il riconoscitore e' creato una volta sola e riutilizzato: istanziarlo per
/// ogni pagina costerebbe una inizializzazione nativa a ogni scansione.
class MlKitOcrService implements OcrService {
  MlKitOcrService({this.script = TextRecognitionScript.latin});

  final TextRecognitionScript script;

  TextRecognizer? _recognizer;

  @override
  Future<List<OcrLine>> recognize({
    required String imagePath,
    required int imageWidth,
    required int imageHeight,
  }) async {
    if (imageWidth <= 0 || imageHeight <= 0) return const [];

    final recognizer = _recognizer ??= TextRecognizer(script: script);
    final recognized = await recognizer.processImage(
      InputImage.fromFilePath(imagePath),
    );

    final lines = <OcrLine>[];
    for (final block in recognized.blocks) {
      for (final line in block.lines) {
        final text = line.text.trim();
        if (text.isEmpty) continue;

        final box = line.boundingBox;
        // ML Kit puo' restituire riquadri che sbordano di qualche pixel dai
        // limiti dell'immagine: senza clamp il testo finirebbe fuori pagina.
        final left = (box.left / imageWidth).clamp(0.0, 1.0);
        final top = (box.top / imageHeight).clamp(0.0, 1.0);
        final width = (box.width / imageWidth).clamp(0.0, 1.0 - left);
        final height = (box.height / imageHeight).clamp(0.0, 1.0 - top);
        if (width <= 0 || height <= 0) continue;

        lines.add(
          OcrLine(
            text: text,
            left: left,
            top: top,
            width: width,
            height: height,
          ),
        );
      }
    }
    return lines;
  }

  @override
  Future<void> dispose() async {
    await _recognizer?.close();
    _recognizer = null;
  }
}

/// Nessun riconoscimento: usata nei test, dove i canali di piattaforma di
/// ML Kit non esistono.
class NoOcrService implements OcrService {
  const NoOcrService();

  @override
  Future<List<OcrLine>> recognize({
    required String imagePath,
    required int imageWidth,
    required int imageHeight,
  }) async =>
      const [];

  @override
  Future<void> dispose() async {}
}
