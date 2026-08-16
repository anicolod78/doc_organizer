import 'package:flutter/foundation.dart';

/// Un codice a barre o QR trovato su una pagina.
///
/// Le coordinate sono normalizzate (0..1) rispetto all'immagine elaborata, come
/// per [OcrLine]: servono a ritagliare il codice quando l'utente decide di
/// estrarlo su una pagina a se'.
@immutable
class BarcodeHit {
  const BarcodeHit({
    required this.format,
    required this.value,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    this.extracted = false,
  });

  factory BarcodeHit.fromJson(Map<String, dynamic> json) => BarcodeHit(
        format: json['format'] as String,
        value: json['value'] as String,
        left: (json['left'] as num).toDouble(),
        top: (json['top'] as num).toDouble(),
        width: (json['width'] as num).toDouble(),
        height: (json['height'] as num).toDouble(),
        extracted: json['extracted'] as bool? ?? false,
      );

  /// Etichetta leggibile del formato, per esempio `QR Code` o `EAN-13`.
  final String format;

  /// Contenuto decodificato, vuoto se il codice non e' stato interpretato.
  final String value;

  final double left;
  final double top;
  final double width;
  final double height;

  /// Vero quando l'utente ha gia' creato la pagina dedicata a questo codice.
  final bool extracted;

  /// Identificatore del codice, stabile tra un rilevamento e l'altro.
  ///
  /// Non si usa la posizione nell'elenco perche' un nuovo rilevamento puo'
  /// restituire i codici in ordine diverso o in numero diverso. Due codici
  /// identici sulla stessa pagina condividono la chiave: e' un caso raro e li
  /// tratta come uno solo.
  String get key => '$format|$value';

  /// Anteprima breve del contenuto, per liste e dialoghi.
  String get shortValue {
    final single = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (single.length <= 40) return single;
    return '${single.substring(0, 39)}…';
  }

  BarcodeHit copyWith({bool? extracted}) => BarcodeHit(
        format: format,
        value: value,
        left: left,
        top: top,
        width: width,
        height: height,
        extracted: extracted ?? this.extracted,
      );

  Map<String, dynamic> toJson() => {
        'format': format,
        'value': value,
        'left': _round(left),
        'top': _round(top),
        'width': _round(width),
        'height': _round(height),
        'extracted': extracted,
      };

  static double _round(double value) => (value * 100000).round() / 100000;
}
