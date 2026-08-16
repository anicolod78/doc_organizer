// Anteprima di come Android compone l'adaptive icon, per verificare la scala del
// soggetto senza installare l'app.
//
//   dart run tool/preview_icon.dart
//
// Scrive due immagini in build/icon_preview: una con la maschera circolare, che
// e' il caso peggiore per gli angoli del disegno, e una a tela piena.
import 'dart:io';
import 'dart:math' as math;

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

/// 4 unita' per ognuna delle 108 della tela dell'adaptive icon.
const int canvasSize = 432;

/// Inset che `flutter_launcher_icons` applica al foreground.
const double foregroundInset = 0.16;

/// Porzione centrale della tela che il sistema mostra.
const double visibleFraction = 72 / 108;

void main() {
  final root = Directory.current.path;
  final foreground = img.decodeImage(
    File(p.join(root, 'assets', 'icon', 'icon_foreground.png'))
        .readAsBytesSync(),
  );
  if (foreground == null) {
    stderr.writeln('Manca assets/icon/icon_foreground.png: '
        'esegui prima dart run tool/make_icons.dart');
    exitCode = 1;
    return;
  }

  final background = _readBackgroundColor(root);
  final outputDir = Directory(p.join(root, 'build', 'icon_preview'))
    ..createSync(recursive: true);

  for (final circular in [true, false]) {
    final image = _compose(foreground, background, circular: circular);
    final path = p.join(
      outputDir.path,
      circular ? 'circle.png' : 'full.png',
    );
    File(path).writeAsBytesSync(img.encodePng(image));
    stdout.writeln('scritto $path');
  }
}

/// Colore di fondo dichiarato in colors.xml, per vedere la stessa composizione
/// che vedra' il sistema.
img.Color _readBackgroundColor(String root) {
  final file = File(
    p.join(root, 'android', 'app', 'src', 'main', 'res', 'values', 'colors.xml'),
  );
  if (file.existsSync()) {
    final match = RegExp(r'ic_launcher_background">#([0-9A-Fa-f]{6})')
        .firstMatch(file.readAsStringSync());
    if (match != null) {
      final value = int.parse(match.group(1)!, radix: 16);
      return img.ColorRgb8(
        (value >> 16) & 0xFF,
        (value >> 8) & 0xFF,
        value & 0xFF,
      );
    }
  }
  return img.ColorRgb8(0x84, 0xB7, 0xDD);
}

img.Image _compose(
  img.Image foreground,
  img.Color background, {
  required bool circular,
}) {
  final canvas = img.Image(
    width: canvasSize,
    height: canvasSize,
    numChannels: 4,
  );
  img.fill(canvas, color: background);

  final inner = (canvasSize * (1 - 2 * foregroundInset)).round();
  final scaled = img.copyResize(
    foreground,
    width: inner,
    height: inner,
    interpolation: img.Interpolation.cubic,
  );
  img.compositeImage(
    canvas,
    scaled,
    dstX: (canvasSize - inner) ~/ 2,
    dstY: (canvasSize - inner) ~/ 2,
  );

  if (!circular) return canvas;

  // Fuori dalla maschera si mette un grigio neutro: quello che sparisce sotto
  // questo grigio e' quello che il launcher taglierebbe via.
  final radius = canvasSize * visibleFraction / 2;
  final center = canvasSize / 2;
  for (var y = 0; y < canvasSize; y++) {
    for (var x = 0; x < canvasSize; x++) {
      final distance = math.sqrt(
        math.pow(x - center, 2) + math.pow(y - center, 2),
      );
      if (distance > radius) {
        canvas.setPixelRgba(x, y, 240, 240, 240, 255);
      }
    }
  }
  return canvas;
}
