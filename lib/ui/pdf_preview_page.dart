import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

/// Anteprima del PDF generato, con stampa e condivisione.
class PdfPreviewPage extends StatelessWidget {
  const PdfPreviewPage({
    super.key,
    required this.title,
    required this.bytes,
    required this.file,
    this.searchable = false,
  });

  final String title;
  final Uint8List bytes;

  /// Copia gia' salvata nella cartella `exports` dell'app.
  final File file;

  /// Almeno una pagina ha il livello di testo invisibile dell'OCR.
  final bool searchable;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('PDF pronto per la stampa')),
      body: PdfPreview(
        build: (format) => bytes,
        // Il documento e' costruito in A4 verticale: cambiare formato qui
        // riscalerebbe soltanto l'anteprima, non il file salvato.
        canChangePageFormat: false,
        canChangeOrientation: false,
        canDebug: false,
        initialPageFormat: PdfPageFormat.a4,
        pdfFileName: p.basename(file.path),
        pdfPreviewPageDecoration: const BoxDecoration(color: Colors.white),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Text(
            'Salvato come ${p.basename(file.path)}'
            '${searchable ? ' · testo ricercabile' : ''}',
            style: Theme.of(context).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}
