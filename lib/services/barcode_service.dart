import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';

import '../models/barcode_hit.dart';

/// Rilevamento di codici a barre e QR su una pagina acquisita.
abstract interface class BarcodeService {
  /// Codici trovati in [imagePath], con coordinate normalizzate rispetto a
  /// [imageWidth] e [imageHeight].
  Future<List<BarcodeHit>> detect({
    required String imagePath,
    required int imageWidth,
    required int imageHeight,
  });

  Future<void> dispose();
}

/// Implementazione con ML Kit Barcode Scanning (on-device, offline).
class MlKitBarcodeService implements BarcodeService {
  MlKitBarcodeService();

  BarcodeScanner? _scanner;

  @override
  Future<List<BarcodeHit>> detect({
    required String imagePath,
    required int imageWidth,
    required int imageHeight,
  }) async {
    if (imageWidth <= 0 || imageHeight <= 0) return const [];

    final scanner = _scanner ??= BarcodeScanner();
    final barcodes = await scanner.processImage(
      InputImage.fromFilePath(imagePath),
    );

    final hits = <BarcodeHit>[];
    for (final barcode in barcodes) {
      final box = barcode.boundingBox;
      // Senza riquadro non si puo' ritagliare nulla: ML Kit restituisce
      // Rect.zero quando non riesce a localizzare il codice.
      if (box.width <= 0 || box.height <= 0) continue;

      final left = (box.left / imageWidth).clamp(0.0, 1.0);
      final top = (box.top / imageHeight).clamp(0.0, 1.0);
      final width = (box.width / imageWidth).clamp(0.0, 1.0 - left);
      final height = (box.height / imageHeight).clamp(0.0, 1.0 - top);
      if (width <= 0 || height <= 0) continue;

      hits.add(
        BarcodeHit(
          format: _formatLabel(barcode.format),
          value: barcode.displayValue ?? barcode.rawValue ?? '',
          left: left,
          top: top,
          width: width,
          height: height,
        ),
      );
    }
    return hits;
  }

  @override
  Future<void> dispose() async {
    await _scanner?.close();
    _scanner = null;
  }

  static String _formatLabel(BarcodeFormat format) => switch (format) {
        BarcodeFormat.qrCode => 'QR Code',
        BarcodeFormat.dataMatrix => 'Data Matrix',
        BarcodeFormat.aztec => 'Aztec',
        BarcodeFormat.pdf417 => 'PDF417',
        BarcodeFormat.ean13 => 'EAN-13',
        BarcodeFormat.ean8 => 'EAN-8',
        BarcodeFormat.upca => 'UPC-A',
        BarcodeFormat.upce => 'UPC-E',
        BarcodeFormat.code128 => 'Code 128',
        BarcodeFormat.code39 => 'Code 39',
        BarcodeFormat.code93 => 'Code 93',
        BarcodeFormat.codabar => 'Codabar',
        BarcodeFormat.itf => 'ITF',
        _ => 'Codice',
      };
}

/// Nessun rilevamento: usata nei test, dove i canali di piattaforma di ML Kit
/// non esistono.
class NoBarcodeService implements BarcodeService {
  const NoBarcodeService();

  @override
  Future<List<BarcodeHit>> detect({
    required String imagePath,
    required int imageWidth,
    required int imageHeight,
  }) async =>
      const [];

  @override
  Future<void> dispose() async {}
}
