import 'package:cunning_document_scanner/cunning_document_scanner.dart';

/// Acquisizione tramite ML Kit Document Scanner (Google Play Services).
///
/// Il rilevamento dei bordi con IA, il ritaglio e la correzione della
/// prospettiva sono a carico dello scanner nativo: [AndroidScannerMode.full]
/// abilita l'intera pipeline con i filtri automatici. I file restituiti stanno
/// in una cache del plugin, vanno copiati subito nel progetto.
class ScannerService {
  const ScannerService();

  /// Massimo di pagine per singola sessione di scansione.
  static const int maxPagesPerSession = 30;

  /// Restituisce i percorsi delle immagini acquisite, o `null` se l'utente
  /// annulla.
  Future<List<String>?> scan({
    ScannerSource source = ScannerSource.camera,
    int maxPages = maxPagesPerSession,
  }) =>
      CunningDocumentScanner.getPictures(
        noOfPages: maxPages,
        scannerSource: source,
        androidScannerMode: AndroidScannerMode.full,
      );

  /// Svuota la cache del plugin dopo l'import nel progetto.
  Future<void> cleanCache() => CunningDocumentScanner.cleanCache();
}
