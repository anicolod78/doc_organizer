import 'dart:io';

import 'package:flutter/material.dart';

/// Miniatura di una pagina elaborata.
///
/// `cacheWidth` fa decodificare il JPEG direttamente alla dimensione utile: le
/// pagine a piena risoluzione sono da diversi megapixel e una lista di venti
/// miniature non decodificate esaurirebbe la memoria.
class PageThumbnail extends StatelessWidget {
  const PageThumbnail({
    super.key,
    required this.file,
    this.width = 56,
    this.height = 78,
  });

  final File file;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.file(
        file,
        // La chiave lega il widget al file: cambiando filtro cambia il nome del
        // file elaborato e l'immagine viene ricaricata da zero.
        key: ValueKey(file.path),
        fit: BoxFit.cover,
        cacheWidth: (width * MediaQuery.devicePixelRatioOf(context) * 2)
            .round()
            .clamp(64, 600),
        errorBuilder: (context, error, stackTrace) => Center(
          child: Icon(Icons.broken_image_outlined, color: colors.outline),
        ),
      ),
    );
  }
}
