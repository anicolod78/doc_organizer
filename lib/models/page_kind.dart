/// Natura di una pagina del progetto.
enum PageKind {
  /// Scansione di un documento.
  document,

  /// Ritaglio di un codice a barre o QR, estratto da un'altra pagina e
  /// destinato a una pagina dedicata del PDF.
  barcode;

  static PageKind fromName(String? name) => PageKind.values.firstWhere(
        (kind) => kind.name == name,
        orElse: () => PageKind.document,
      );
}
