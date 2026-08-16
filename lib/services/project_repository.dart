import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/scan_page.dart';
import '../models/scan_project.dart';

/// Persistenza su file system: un progetto per cartella.
///
///     <documenti app>/projects/<idProgetto>/project.json
///     <documenti app>/projects/<idProgetto>/pages/<idPagina>_orig.jpg
///     <documenti app>/projects/<idProgetto>/pages/<idPagina>_v<n>.jpg
///     <documenti app>/exports/<titolo>.pdf
///
/// Niente database: i metadati sono pochi e stanno accanto alle immagini, cosi'
/// eliminare un progetto e' una singola `delete(recursive: true)`.
class ProjectRepository {
  ProjectRepository({Uuid? uuid, Directory? baseDirectory})
      : _uuid = uuid ?? const Uuid(),
        _baseDirectory = baseDirectory;

  static const String _metadataFileName = 'project.json';

  final Uuid _uuid;

  /// Radice alternativa dello storage; se `null` si usa la cartella documenti
  /// dell'app. Serve ai test, che non hanno i canali di piattaforma.
  final Directory? _baseDirectory;

  Directory? _root;
  Directory? _exports;

  Future<void> init() async {
    final documents =
        _baseDirectory ?? await getApplicationDocumentsDirectory();
    _root = await Directory(p.join(documents.path, 'projects'))
        .create(recursive: true);
    _exports = await Directory(p.join(documents.path, 'exports'))
        .create(recursive: true);
  }

  Directory get _requireRoot {
    final root = _root;
    if (root == null) {
      throw StateError('ProjectRepository.init() non e\' stato chiamato');
    }
    return root;
  }

  Directory projectDir(String projectId) =>
      Directory(p.join(_requireRoot.path, projectId));

  Directory pagesDir(String projectId) =>
      Directory(p.join(projectDir(projectId).path, 'pages'));

  File originalFile(String projectId, ScanPage page) =>
      File(p.join(pagesDir(projectId).path, page.originalName));

  File processedFile(String projectId, ScanPage page) =>
      File(p.join(pagesDir(projectId).path, page.processedName));

  /// File nella cartella delle pagine, per nome: serve a creare i file di una
  /// pagina che non esiste ancora, come il ritaglio di un codice.
  File pageFile(String projectId, String fileName) =>
      File(p.join(pagesDir(projectId).path, fileName));

  String newId() => _uuid.v4();

  /// Progetti presenti su disco, dal piu' recente al piu' vecchio.
  ///
  /// Una cartella con metadati illeggibili viene ignorata invece di far
  /// fallire l'intero elenco.
  Future<List<ScanProject>> loadProjects() async {
    final projects = <ScanProject>[];
    await for (final entity in _requireRoot.list()) {
      if (entity is! Directory) continue;
      final metadata = File(p.join(entity.path, _metadataFileName));
      if (!await metadata.exists()) continue;
      try {
        final json = jsonDecode(await metadata.readAsString());
        projects.add(ScanProject.fromJson(json as Map<String, dynamic>));
      } on Object {
        continue;
      }
    }
    projects.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return projects;
  }

  Future<ScanProject> createProject(String title) async {
    final now = DateTime.now();
    final project = ScanProject(
      id: newId(),
      title: title,
      createdAt: now,
      updatedAt: now,
      pages: const [],
    );
    await pagesDir(project.id).create(recursive: true);
    await save(project);
    return project;
  }

  Future<void> save(ScanProject project) async {
    final dir = projectDir(project.id);
    await dir.create(recursive: true);
    final metadata = File(p.join(dir.path, _metadataFileName));
    await metadata.writeAsString(jsonEncode(project.toJson()), flush: true);
  }

  Future<void> deleteProject(String projectId) async {
    final dir = projectDir(projectId);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  /// Copia in locale un'immagine restituita dallo scanner.
  ///
  /// Serve perche' i file del plugin vivono in una cache che viene ripulita:
  /// senza copia il progetto perderebbe le pagine.
  Future<String> importOriginal({
    required String projectId,
    required String pageId,
    required String sourcePath,
  }) async {
    final pages = await pagesDir(projectId).create(recursive: true);
    final extension = p.extension(sourcePath).toLowerCase();
    final name = '${pageId}_orig${extension.isEmpty ? '.jpg' : extension}';
    await File(sourcePath).copy(p.join(pages.path, name));
    return name;
  }

  Future<void> deletePageFiles(String projectId, ScanPage page) async {
    for (final file in [
      originalFile(projectId, page),
      processedFile(projectId, page),
    ]) {
      if (await file.exists()) {
        await file.delete();
      }
    }
  }

  /// Elimina i file elaborati di versioni precedenti della pagina.
  Future<void> pruneProcessedFiles(String projectId, ScanPage page) async {
    final dir = pagesDir(projectId);
    if (!await dir.exists()) return;
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (name.startsWith('${page.id}_v') && name != page.processedName) {
        await entity.delete();
      }
    }
  }

  Future<File> exportTarget(String fileName) async {
    final exports = _exports ?? await getApplicationDocumentsDirectory();
    return File(p.join(exports.path, fileName));
  }
}
