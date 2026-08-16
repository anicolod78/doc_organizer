/// Filtro applicato a una pagina scansionata.
///
/// Il filtro non modifica mai il file originale: viene sempre rigenerato un
/// file derivato, cosi' l'utente puo' cambiare idea senza perdere qualita'.
enum PageFilter {
  /// Nessuna elaborazione oltre a rotazione e ridimensionamento.
  original('Originale'),

  /// Contrasto e luminosita' spinti: buono per fogli fotografati a colori.
  enhanced('Migliora'),

  /// Scala di grigi.
  grayscale('Grigi'),

  /// Bianco e nero con soglia adattiva (aspetto "fotocopia").
  blackWhite('B/N');

  const PageFilter(this.label);

  /// Etichetta mostrata nella UI.
  final String label;

  static PageFilter fromName(String? name) => PageFilter.values.firstWhere(
        (filter) => filter.name == name,
        orElse: () => PageFilter.enhanced,
      );
}
