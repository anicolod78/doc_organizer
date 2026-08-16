// Genera le sorgenti dell'icona a partire da docorganizer.jpg.
//
//   dart run tool/make_icons.dart
//   dart run flutter_launcher_icons
//
// Produce due file, perche' Android usa due modelli diversi di icona:
//
//   assets/icon/icon.png             quadrata, soggetto sul proprio fondo
//   assets/icon/icon_foreground.png  solo soggetto su trasparenza, per
//                                    l'adaptive icon (il fondo e' un colore)
//
// L'immagine di partenza e' panoramica e con molto fondo attorno al soggetto:
// usata cosi' com'e' darebbe un'icona con un disegno minuscolo al centro. Lo
// script ritaglia il soggetto e lo riposiziona alle proporzioni giuste.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

/// Lato delle immagini prodotte: 1024 e' la dimensione che si aspettano gli
/// strumenti di generazione, che poi ricampionano verso il basso.
const int canvasSize = 1024;

/// Quanto del lato occupa il soggetto nell'icona classica.
const double legacyFill = 0.78;

/// Quanto ne occupa nell'adaptive icon.
///
/// Il conto tiene dentro tre vincoli in fila.
///
/// La tela dell'adaptive icon e' di 108 unita' ma il sistema ne mostra 72 al
/// centro, e con maschera circolare il cerchio visibile ha diametro 72. Il
/// soggetto e' quasi quadrato, quindi cio' che deve stare nel cerchio e' la sua
/// **diagonale**, non il lato: un lato di 72 sporgerebbe di 40 unita' agli angoli.
/// Il lato utile e' quindi 72 / radice(2) = 51.
///
/// In piu' `flutter_launcher_icons` avvolge il foreground in un inset del 16% per
/// lato, che lascia al disegno 108 * 0,68 = 73,4 unita'.
///
/// Quindi 73,4 * 0,7 = 51,4: il soggetto arriva al bordo del cerchio senza
/// esserne tagliato. Si controlla con `dart run tool/preview_icon.dart`.
const double adaptiveFill = 0.7;

/// Distanza dal colore di fondo oltre la quale un pixel e' soggetto.
///
/// Il fondo dell'immagine di partenza non e' piatto: sfuma fino a circa 25 unita'
/// dal proprio colore mediano, e il 90% dei pixel sta entro 30 (misurato).
const double subjectDistance = 30;

void main(List<String> args) {
  final root = Directory.current.path;
  final sourcePath = args.isNotEmpty
      ? args.first
      : p.join(root, 'docorganizer.jpg');

  final source = img.decodeImage(File(sourcePath).readAsBytesSync());
  if (source == null) {
    stderr.writeln('Immagine non leggibile: $sourcePath');
    exitCode = 1;
    return;
  }

  final background = _backgroundColor(source);
  final alpha = _subjectAlpha(source, background);
  final bounds = _alphaBounds(alpha, source.width, source.height);
  if (bounds == null) {
    stderr.writeln('Nessun soggetto distinguibile dal fondo');
    exitCode = 1;
    return;
  }
  final (x, y, width, height) = bounds;

  final outputDir = Directory(p.join(root, 'assets', 'icon'))
    ..createSync(recursive: true);

  // Icona classica: il ritaglio dell'immagine originale, senza passare dalla
  // maschera. Il fondo e' quello vero del disegno, quindi nessun artefatto di
  // scontorno e nessun bordo da nascondere.
  _write(
    p.join(outputDir.path, 'icon.png'),
    _compose(
      img.copyCrop(source, x: x, y: y, width: width, height: height),
      fill: legacyFill,
      background: background,
    ),
  );

  // Adaptive icon: solo il soggetto, il fondo lo mette Android come colore.
  final cutout = img.copyCrop(
    _applyAlpha(source, alpha),
    x: x,
    y: y,
    width: width,
    height: height,
  );
  _write(
    p.join(outputDir.path, 'icon_foreground.png'),
    _compose(cutout, fill: adaptiveFill),
  );

  final hex = '#${_hex(background.r)}${_hex(background.g)}${_hex(background.b)}';
  stdout.writeln('soggetto: ${width}x$height px in ($x,$y)');
  stdout.writeln('colore di fondo: $hex');
}

void _write(String path, img.Image image) {
  File(path).writeAsBytesSync(img.encodePng(image));
  stdout.writeln('scritto $path');
}

String _hex(num value) =>
    value.round().clamp(0, 255).toRadixString(16).padLeft(2, '0').toUpperCase();

/// Colore del fondo, stimato come mediana dei pixel del bordo.
///
/// La mediana ignora eventuali elementi che toccano il bordo, cosa che una media
/// non farebbe.
img.Color _backgroundColor(img.Image image) {
  final reds = <int>[];
  final greens = <int>[];
  final blues = <int>[];
  void sample(int x, int y) {
    final pixel = image.getPixel(x, y);
    reds.add(pixel.r.round());
    greens.add(pixel.g.round());
    blues.add(pixel.b.round());
  }

  for (var x = 0; x < image.width; x += 4) {
    sample(x, 0);
    sample(x, image.height - 1);
  }
  for (var y = 0; y < image.height; y += 4) {
    sample(0, y);
    sample(image.width - 1, y);
  }

  int median(List<int> values) {
    values.sort();
    return values[values.length ~/ 2];
  }

  return img.ColorRgb8(median(reds), median(greens), median(blues));
}

/// Canale alfa del soggetto, come maschera di regione e non di colore.
///
/// Scontornare per somiglianza di colore qui non funziona: il disegno contiene
/// lo stesso azzurro chiaro del fondo (i fogli, le lettere, i bordi in luce), e
/// una soglia sulla distanza li bucherebbe. Quindi la distanza serve solo a
/// trovare il contorno; dentro quel contorno tutto resta opaco:
///
///   1. pixel lontani dal fondo -> maschera grezza
///   2. si tengono solo le macchie interne e grandi: la sfumatura del fondo
///      supera la soglia in qualche punto verso gli angoli, e quelle macchie
///      toccano il bordo dell'immagine mentre il disegno no
///   3. dilatazione, per chiudere i tratti sottili interrotti
///   4. riempimento dei buchi: il fondo vero e' solo quello raggiungibile dal
///      bordo dell'immagine, tutto il resto e' interno al disegno
///   5. sfocatura leggera, per un bordo morbido invece che a scaletta
Uint8List _subjectAlpha(img.Image source, img.Color background) {
  final width = source.width;
  final height = source.height;
  final mask = Uint8List(width * height);

  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final pixel = source.getPixel(x, y);
      final distance = math.sqrt(
        math.pow(pixel.r - background.r, 2) +
            math.pow(pixel.g - background.g, 2) +
            math.pow(pixel.b - background.b, 2),
      );
      if (distance > subjectDistance) mask[y * width + x] = 1;
    }
  }

  _keepInteriorBlobs(mask, width, height);
  _dilate(mask, width, height, 2);
  _fillEnclosed(mask, width, height);
  return _softEdges(mask, width, height, 2);
}

/// Tiene solo le macchie che non toccano il bordo e che sono abbastanza grandi.
///
/// Serve a togliere di mezzo la sfumatura del fondo, che in qualche punto supera
/// la soglia: sono macchie attaccate al bordo dell'immagine, mentre il disegno e'
/// centrato e staccato. Senza questo passaggio il riempimento dei buchi si
/// troverebbe la strada sbarrata e finirebbe per marcare come soggetto mezza
/// immagine.
void _keepInteriorBlobs(
  Uint8List mask,
  int width,
  int height, {
  double minAreaFraction = 0.0005,
}) {
  final minArea = (width * height * minAreaFraction).round();
  final visited = Uint8List(mask.length);
  final keep = Uint8List(mask.length);

  for (var start = 0; start < mask.length; start++) {
    if (mask[start] == 0 || visited[start] != 0) continue;

    final blob = <int>[];
    final stack = <int>[start];
    visited[start] = 1;
    var touchesBorder = false;

    while (stack.isNotEmpty) {
      final index = stack.removeLast();
      blob.add(index);
      final x = index % width;
      final y = index ~/ width;
      if (x == 0 || y == 0 || x == width - 1 || y == height - 1) {
        touchesBorder = true;
      }
      void visit(int next) {
        if (mask[next] == 0 || visited[next] != 0) return;
        visited[next] = 1;
        stack.add(next);
      }

      if (x > 0) visit(index - 1);
      if (x < width - 1) visit(index + 1);
      if (y > 0) visit(index - width);
      if (y < height - 1) visit(index + width);
    }

    if (touchesBorder || blob.length < minArea) continue;
    for (final index in blob) {
      keep[index] = 1;
    }
  }

  mask.setAll(0, keep);
}

/// Dilatazione binaria con due passate 1D, orizzontale e verticale.
void _dilate(Uint8List mask, int width, int height, int radius) {
  final temp = Uint8List(mask.length);
  for (var y = 0; y < height; y++) {
    final row = y * width;
    for (var x = 0; x < width; x++) {
      var value = 0;
      for (var d = -radius; d <= radius && value == 0; d++) {
        final sx = x + d;
        if (sx < 0 || sx >= width) continue;
        value = mask[row + sx];
      }
      temp[row + x] = value;
    }
  }
  for (var x = 0; x < width; x++) {
    for (var y = 0; y < height; y++) {
      var value = 0;
      for (var d = -radius; d <= radius && value == 0; d++) {
        final sy = y + d;
        if (sy < 0 || sy >= height) continue;
        value = temp[sy * width + x];
      }
      mask[y * width + x] = value;
    }
  }
}

/// Marca come soggetto ogni zona di fondo che non tocca il bordo dell'immagine.
///
/// E' un riempimento a partire dal bordo sulla maschera del fondo: quello che
/// non viene raggiunto e' un buco interno al disegno (l'azzurro dentro un foglio,
/// il vuoto dentro una lettera) e va reso opaco.
void _fillEnclosed(Uint8List mask, int width, int height) {
  final reached = Uint8List(mask.length);
  final stack = <int>[];

  void push(int index) {
    if (mask[index] != 0 || reached[index] != 0) return;
    reached[index] = 1;
    stack.add(index);
  }

  for (var x = 0; x < width; x++) {
    push(x);
    push((height - 1) * width + x);
  }
  for (var y = 0; y < height; y++) {
    push(y * width);
    push(y * width + width - 1);
  }

  while (stack.isNotEmpty) {
    final index = stack.removeLast();
    final x = index % width;
    final y = index ~/ width;
    if (x > 0) push(index - 1);
    if (x < width - 1) push(index + 1);
    if (y > 0) push(index - width);
    if (y < height - 1) push(index + width);
  }

  for (var i = 0; i < mask.length; i++) {
    if (mask[i] == 0 && reached[i] == 0) mask[i] = 1;
  }
}

/// Converte la maschera binaria in alfa 0-255 con un bordo sfumato.
Uint8List _softEdges(Uint8List mask, int width, int height, int radius) {
  final horizontal = Uint8List(mask.length);
  final window = radius * 2 + 1;

  for (var y = 0; y < height; y++) {
    final row = y * width;
    for (var x = 0; x < width; x++) {
      var sum = 0;
      for (var d = -radius; d <= radius; d++) {
        final sx = (x + d).clamp(0, width - 1);
        sum += mask[row + sx];
      }
      horizontal[row + x] = (sum * 255 / window).round();
    }
  }

  final alpha = Uint8List(mask.length);
  for (var x = 0; x < width; x++) {
    for (var y = 0; y < height; y++) {
      var sum = 0;
      for (var d = -radius; d <= radius; d++) {
        final sy = (y + d).clamp(0, height - 1);
        sum += horizontal[sy * width + x];
      }
      alpha[y * width + x] = (sum / window).round();
    }
  }
  return alpha;
}

/// Copia dell'immagine con il canale alfa fornito.
img.Image _applyAlpha(img.Image source, Uint8List alpha) {
  final output = img.Image(
    width: source.width,
    height: source.height,
    numChannels: 4,
  );
  for (var y = 0; y < source.height; y++) {
    for (var x = 0; x < source.width; x++) {
      final pixel = source.getPixel(x, y);
      output.setPixelRgba(
        x,
        y,
        pixel.r,
        pixel.g,
        pixel.b,
        alpha[y * source.width + x],
      );
    }
  }
  return output;
}

/// Riquadro che racchiude i pixel opachi, come (x, y, width, height).
(int, int, int, int)? _alphaBounds(
  Uint8List alpha,
  int width,
  int height, {
  int threshold = 128,
}) {
  var minX = width;
  var minY = height;
  var maxX = -1;
  var maxY = -1;

  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (alpha[y * width + x] < threshold) continue;
      if (x < minX) minX = x;
      if (y < minY) minY = y;
      if (x > maxX) maxX = x;
      if (y > maxY) maxY = y;
    }
  }
  if (maxX < 0) return null;
  return (minX, minY, maxX - minX + 1, maxY - minY + 1);
}

/// Colloca il soggetto al centro di una tela quadrata.
img.Image _compose(
  img.Image subject, {
  required double fill,
  img.Color? background,
}) {
  final canvas = img.Image(
    width: canvasSize,
    height: canvasSize,
    numChannels: 4,
  );
  if (background == null) {
    // Trasparente: senza questo l'immagine nasce nera opaca.
    img.fill(canvas, color: img.ColorRgba8(0, 0, 0, 0));
  } else {
    img.fill(canvas, color: background);
  }

  final target = canvasSize * fill;
  final scale = target / math.max(subject.width, subject.height);
  final scaled = img.copyResize(
    subject,
    width: math.max(1, (subject.width * scale).round()),
    height: math.max(1, (subject.height * scale).round()),
    interpolation: img.Interpolation.cubic,
  );

  img.compositeImage(
    canvas,
    scaled,
    dstX: (canvasSize - scaled.width) ~/ 2,
    dstY: (canvasSize - scaled.height) ~/ 2,
  );
  return canvas;
}
