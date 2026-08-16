import 'scan_page.dart';

/// Progetto contenitore: un titolo piu' l'elenco ordinato delle pagine.
///
/// L'ordine della lista [pages] e' esattamente l'ordine delle pagine nel PDF.
class ScanProject {
  const ScanProject({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    required this.pages,
  });

  factory ScanProject.fromJson(Map<String, dynamic> json) => ScanProject(
        id: json['id'] as String,
        title: json['title'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
        updatedAt: DateTime.parse(json['updatedAt'] as String),
        pages: (json['pages'] as List<dynamic>? ?? const [])
            .map((page) => ScanPage.fromJson(page as Map<String, dynamic>))
            .toList(),
      );

  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<ScanPage> pages;

  ScanProject copyWith({
    String? title,
    DateTime? updatedAt,
    List<ScanPage>? pages,
  }) =>
      ScanProject(
        id: id,
        title: title ?? this.title,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        pages: pages ?? this.pages,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'pages': pages.map((page) => page.toJson()).toList(),
      };
}
