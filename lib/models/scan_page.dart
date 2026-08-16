import 'barcode_hit.dart';
import 'ocr_line.dart';
import 'page_filter.dart';
import 'page_kind.dart';

/// Una singola pagina acquisita all'interno di un progetto.
///
/// Sul disco esistono due file per pagina, entrambi nella cartella `pages` del
/// progetto: l'originale restituito dallo scanner e la versione elaborata usata
/// per anteprima e PDF. Il nome del file elaborato contiene un numero di
/// versione: rigenerando con un nome nuovo si evita del tutto la cache immagini
/// di Flutter, che altrimenti continuerebbe a mostrare il file precedente.
class ScanPage {
  const ScanPage({
    required this.id,
    required this.originalName,
    required this.processedName,
    required this.filter,
    required this.sharpen,
    required this.rotation,
    required this.renderVersion,
    required this.createdAt,
    this.width = 0,
    this.height = 0,
    this.textLines = const [],
    this.kind = PageKind.document,
    this.barcodes = const [],
    this.sourcePageId,
    this.sourceBarcodeKey,
  });

  factory ScanPage.fromJson(Map<String, dynamic> json) => ScanPage(
        id: json['id'] as String,
        originalName: json['originalName'] as String,
        processedName: json['processedName'] as String,
        filter: PageFilter.fromName(json['filter'] as String?),
        sharpen: json['sharpen'] as bool? ?? false,
        rotation: json['rotation'] as int? ?? 0,
        renderVersion: json['renderVersion'] as int? ?? 1,
        createdAt: DateTime.parse(json['createdAt'] as String),
        width: json['width'] as int? ?? 0,
        height: json['height'] as int? ?? 0,
        textLines: (json['textLines'] as List<dynamic>? ?? const [])
            .map((line) => OcrLine.fromJson(line as Map<String, dynamic>))
            .toList(),
        kind: PageKind.fromName(json['kind'] as String?),
        barcodes: (json['barcodes'] as List<dynamic>? ?? const [])
            .map((hit) => BarcodeHit.fromJson(hit as Map<String, dynamic>))
            .toList(),
        sourcePageId: json['sourcePageId'] as String?,
        sourceBarcodeKey: json['sourceBarcodeKey'] as String?,
      );

  final String id;
  final String originalName;
  final String processedName;
  final PageFilter filter;
  final bool sharpen;

  /// Rotazione in quarti di giro in senso orario (0-3).
  final int rotation;

  /// Incrementato a ogni rielaborazione, fa parte di [processedName].
  final int renderVersion;

  final DateTime createdAt;

  /// Dimensioni in pixel del file elaborato. Servono a riconoscere il testo
  /// senza dover ridecodificare l'immagine e a scegliere se ruotare la pagina
  /// nel PDF.
  final int width;
  final int height;

  /// Testo riconosciuto (OCR), vuoto se non ancora eseguito o senza risultati.
  final List<OcrLine> textLines;

  final PageKind kind;

  /// Codici a barre e QR rilevati su questa pagina.
  final List<BarcodeHit> barcodes;

  /// Per una pagina di tipo [PageKind.barcode]: da quale pagina e' stata
  /// ritagliata e quale codice rappresenta ([BarcodeHit.key]).
  ///
  /// Il legame serve a rimettere il codice tra quelli da estrarre se l'utente
  /// elimina questa pagina: senza di esso il codice resterebbe segnato come
  /// estratto pur non avendo piu' alcuna pagina.
  final String? sourcePageId;
  final String? sourceBarcodeKey;

  bool get isLandscape => width > height;

  /// Codici rilevati per cui non e' ancora stata creata la pagina dedicata.
  Iterable<BarcodeHit> get pendingBarcodes =>
      barcodes.where((hit) => !hit.extracted);

  ScanPage copyWith({
    String? processedName,
    PageFilter? filter,
    bool? sharpen,
    int? rotation,
    int? renderVersion,
    int? width,
    int? height,
    List<OcrLine>? textLines,
    PageKind? kind,
    List<BarcodeHit>? barcodes,
    String? sourcePageId,
    String? sourceBarcodeKey,
  }) =>
      ScanPage(
        id: id,
        originalName: originalName,
        processedName: processedName ?? this.processedName,
        filter: filter ?? this.filter,
        sharpen: sharpen ?? this.sharpen,
        rotation: rotation ?? this.rotation,
        renderVersion: renderVersion ?? this.renderVersion,
        createdAt: createdAt,
        width: width ?? this.width,
        height: height ?? this.height,
        textLines: textLines ?? this.textLines,
        kind: kind ?? this.kind,
        barcodes: barcodes ?? this.barcodes,
        sourcePageId: sourcePageId ?? this.sourcePageId,
        sourceBarcodeKey: sourceBarcodeKey ?? this.sourceBarcodeKey,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'originalName': originalName,
        'processedName': processedName,
        'filter': filter.name,
        'sharpen': sharpen,
        'rotation': rotation,
        'renderVersion': renderVersion,
        'createdAt': createdAt.toIso8601String(),
        'width': width,
        'height': height,
        'textLines': textLines.map((line) => line.toJson()).toList(),
        'kind': kind.name,
        'barcodes': barcodes.map((hit) => hit.toJson()).toList(),
        'sourcePageId': sourcePageId,
        'sourceBarcodeKey': sourceBarcodeKey,
      };
}
