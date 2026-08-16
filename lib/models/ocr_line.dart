import 'package:flutter/foundation.dart';

/// Una riga di testo riconosciuta su una pagina.
///
/// Le coordinate sono normalizzate (0..1) rispetto all'immagine elaborata, non
/// in pixel: cosi' restano valide anche se in futuro cambia la risoluzione di
/// esportazione, e il generatore PDF puo' usarle senza conoscere le dimensioni
/// del file di partenza.
@immutable
class OcrLine {
  const OcrLine({
    required this.text,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  factory OcrLine.fromJson(Map<String, dynamic> json) => OcrLine(
        text: json['text'] as String,
        left: (json['left'] as num).toDouble(),
        top: (json['top'] as num).toDouble(),
        width: (json['width'] as num).toDouble(),
        height: (json['height'] as num).toDouble(),
      );

  final String text;
  final double left;
  final double top;
  final double width;
  final double height;

  Map<String, dynamic> toJson() => {
        'text': text,
        'left': _round(left),
        'top': _round(top),
        'width': _round(width),
        'height': _round(height),
      };

  /// Cinque decimali bastano: su un lato di 2600 px sono 0,026 px.
  static double _round(double value) => (value * 100000).round() / 100000;
}
