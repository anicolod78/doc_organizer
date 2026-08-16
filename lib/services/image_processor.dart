import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

import '../models/page_filter.dart';

/// Parametri di una singola elaborazione. Contiene solo tipi primitivi ed enum
/// perche' viene spedito a un isolate da [ImageProcessor.run].
@immutable
class ProcessRequest {
  const ProcessRequest({
    required this.sourcePath,
    required this.targetPath,
    required this.filter,
    required this.sharpen,
    required this.rotation,
    this.jpegQuality = 88,
  });

  final String sourcePath;
  final String targetPath;
  final PageFilter filter;
  final bool sharpen;

  /// Quarti di giro in senso orario.
  final int rotation;

  /// Le pagine dei codici usano una qualita' piu' alta: la compressione
  /// ammorbidisce i bordi dei moduli e rende il codice piu' difficile da leggere.
  final int jpegQuality;
}

/// Ritaglio di una porzione dell'immagine, in coordinate normalizzate.
@immutable
class CropRequest {
  const CropRequest({
    required this.sourcePath,
    required this.targetPath,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    this.padding = 0.08,
  });

  final String sourcePath;
  final String targetPath;

  /// Riquadro da estrarre, normalizzato 0..1.
  final double left;
  final double top;
  final double width;
  final double height;

  /// Margine aggiunto attorno al riquadro, come frazione del suo lato.
  ///
  /// I lettori di codici hanno bisogno di una zona chiara attorno al simbolo
  /// (la "quiet zone"): un ritaglio al filo dei moduli spesso non si legge.
  final double padding;
}

/// Esito di un'elaborazione: le dimensioni servono a normalizzare i riquadri
/// dell'OCR e a decidere l'orientamento nel PDF.
@immutable
class ProcessResult {
  const ProcessResult({
    required this.width,
    required this.height,
    required this.byteSize,
  });

  final int width;
  final int height;
  final int byteSize;
}

/// Rotazione, ridimensionamento e filtri, eseguiti fuori dall'isolate della UI.
class ImageProcessor {
  const ImageProcessor();

  /// Lato lungo massimo del file elaborato: ~220 dpi su A4, qualita' di stampa
  /// buona senza far esplodere memoria e dimensione del PDF.
  static const int maxLongSide = 2600;


  /// Lato lungo minimo di un ritaglio: sotto questa soglia viene ingrandito.
  static const int minCropLongSide = 1200;

  /// Qualita' JPEG per ritagli e pagine dei codici.
  static const int highJpegQuality = 95;

  /// Elabora [request] e restituisce le caratteristiche del file scritto.
  Future<ProcessResult> run(ProcessRequest request) =>
      compute(_processImage, request);

  /// Ritaglia una porzione dell'immagine e la scrive su file.
  Future<ProcessResult> crop(CropRequest request) =>
      compute(_cropImage, request);
}

ProcessResult _processImage(ProcessRequest request) {
  final bytes = File(request.sourcePath).readAsBytesSync();
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw const FormatException('Immagine non leggibile');
  }

  var image = img.bakeOrientation(decoded);

  // Un JPEG in scala di grigi si decodifica con un solo canale, e su un pixel a
  // un canale i getter `g` e `b` valgono 0: il codificatore JPEG legge tutti e
  // tre i canali e produrrebbe un'immagine rossa. Si normalizza subito a RGB.
  if (image.numChannels < 3) {
    image = image.convert(numChannels: 3);
  }

  final quarterTurns = request.rotation % 4;
  if (quarterTurns != 0) {
    image = img.copyRotate(image, angle: quarterTurns * 90);
  }

  final longSide = math.max(image.width, image.height);
  if (longSide > ImageProcessor.maxLongSide) {
    final scale = ImageProcessor.maxLongSide / longSide;
    image = img.copyResize(
      image,
      width: math.max(1, (image.width * scale).round()),
      height: math.max(1, (image.height * scale).round()),
      interpolation: img.Interpolation.average,
    );
  }

  // Prima la nitidezza, poi il filtro: applicare la maschera di contrasto dopo
  // una soglia bianco/nero non avrebbe alcun effetto utile.
  if (request.sharpen) {
    image = img.convolution(
      image,
      filter: const [0, -1, 0, -1, 5, -1, 0, -1, 0],
      div: 1,
    );
  }

  switch (request.filter) {
    case PageFilter.original:
      break;
    case PageFilter.enhanced:
      image = img.adjustColor(image, contrast: 1.25, saturation: 1.05);
      break;
    case PageFilter.grayscale:
      image = img.adjustColor(img.grayscale(image), contrast: 1.15);
      break;
    case PageFilter.blackWhite:
      image = _adaptiveThreshold(image);
      break;
  }

  final encoded = img.encodeJpg(image, quality: request.jpegQuality);
  final target = File(request.targetPath);
  target.parent.createSync(recursive: true);
  target.writeAsBytesSync(encoded, flush: true);
  return ProcessResult(
    width: image.width,
    height: image.height,
    byteSize: encoded.length,
  );
}

ProcessResult _cropImage(CropRequest request) {
  final bytes = File(request.sourcePath).readAsBytesSync();
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw const FormatException('Immagine non leggibile');
  }

  var source = img.bakeOrientation(decoded);
  if (source.numChannels < 3) {
    source = source.convert(numChannels: 3);
  }

  final padX = request.width * request.padding;
  final padY = request.height * request.padding;
  final left = ((request.left - padX) * source.width).round();
  final top = ((request.top - padY) * source.height).round();
  final right = ((request.left + request.width + padX) * source.width).round();
  final bottom =
      ((request.top + request.height + padY) * source.height).round();

  final x = left.clamp(0, source.width - 1);
  final y = top.clamp(0, source.height - 1);
  final width = (right - x).clamp(1, source.width - x);
  final height = (bottom - y).clamp(1, source.height - y);

  var cropped = img.copyCrop(source, x: x, y: y, width: width, height: height);

  // Un codice ritagliato e' spesso di poche centinaia di pixel: stampato a
  // pagina intera risulterebbe sfocato. L'ingrandimento e' a fattore intero e
  // "nearest", che duplica i pixel senza sfumare i bordi dei moduli: non
  // aggiunge dettaglio ma mantiene il codice leggibile dallo scanner.
  final longSide = math.max(cropped.width, cropped.height);
  if (longSide < ImageProcessor.minCropLongSide) {
    final factor = (ImageProcessor.minCropLongSide / longSide).ceil();
    cropped = img.copyResize(
      cropped,
      width: cropped.width * factor,
      height: cropped.height * factor,
      interpolation: img.Interpolation.nearest,
    );
  }

  final encoded = img.encodeJpg(
    cropped,
    quality: ImageProcessor.highJpegQuality,
  );
  final target = File(request.targetPath);
  target.parent.createSync(recursive: true);
  target.writeAsBytesSync(encoded, flush: true);
  return ProcessResult(
    width: cropped.width,
    height: cropped.height,
    byteSize: encoded.length,
  );
}

/// Bianco e nero con soglia locale.
///
/// La media locale viene ricavata riducendo il grigio di 8x (media dei pixel) e
/// riportandolo alla dimensione originale in interpolazione lineare: e'
/// equivalente a una grande finestra di media, ma costa una frazione della
/// memoria di un'immagine integrale a piena risoluzione. Il fattore 0.92
/// sposta la soglia sotto la media locale, altrimenti la grana della carta
/// bianca verrebbe letta come inchiostro.
img.Image _adaptiveThreshold(img.Image source) {
  final gray = img.grayscale(source).convert(numChannels: 1);
  final width = gray.width;
  final height = gray.height;

  final small = img.copyResize(
    gray,
    width: math.max(1, width ~/ 8),
    height: math.max(1, height ~/ 8),
    interpolation: img.Interpolation.average,
  );
  final localMean = img.copyResize(
    small,
    width: width,
    height: height,
    interpolation: img.Interpolation.linear,
  );

  // L'uscita e' a tre canali anche se contiene solo bianco e nero: i pixel a un
  // canale hanno `g` e `b` a zero e il JPEG risultante sarebbe rosso.
  final output = img.Image(width: width, height: height);
  final grayBytes = gray.toUint8List();
  final meanBytes = localMean.toUint8List();
  final outputBytes = output.toUint8List();

  final count = math.min(
    outputBytes.length ~/ 3,
    math.min(grayBytes.length, meanBytes.length),
  );
  for (var i = 0, offset = 0; i < count; i++, offset += 3) {
    final value = grayBytes[i] > meanBytes[i] * 0.92 ? 255 : 0;
    outputBytes[offset] = value;
    outputBytes[offset + 1] = value;
    outputBytes[offset + 2] = value;
  }
  return output;
}
