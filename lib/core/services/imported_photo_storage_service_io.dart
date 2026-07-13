import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// Stores imported photos inside the app sandbox so later gallery renders do
/// not depend on one-time file picker permissions or temporary album exports.
class ImportedPhotoStorageService {
  const ImportedPhotoStorageService({
    Future<Directory> Function()? baseDirectoryResolver,
  }) : _baseDirectoryResolver = baseDirectoryResolver;

  final Future<Directory> Function()? _baseDirectoryResolver;

  Future<String> importFilePath(
    String sourcePath, {
    String? preferredFileName,
  }) {
    return importFile(File(sourcePath), preferredFileName: preferredFileName);
  }

  Future<String> importFile(File source, {String? preferredFileName}) async {
    final bytes = await source.readAsBytes();
    return importBytes(
      bytes,
      preferredFileName: preferredFileName ?? _fileName(source.path),
    );
  }

  Future<String> contentHashForFile(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  String contentHashForBytes(Uint8List bytes) =>
      sha256.convert(bytes).toString();

  /// Whether [path] points inside Travel Mate's imported-photo directory.
  ///
  /// This only classifies the path; it never deletes or modifies the file.
  Future<bool> isPrivateCopyPath(String path) async {
    if (path.trim().isEmpty) return false;
    final photoDir = await _photoDirectory();
    final directoryPrefix =
        '${photoDir.absolute.path}${Platform.pathSeparator}';
    return File(path).absolute.path.startsWith(directoryPrefix);
  }

  Future<String> importBytes(
    Uint8List bytes, {
    required String preferredFileName,
  }) async {
    if (bytes.isEmpty) {
      throw const FileSystemException('Cannot import an empty photo file.');
    }

    final dir = await _photoDirectory();
    final digest = contentHashForBytes(bytes).substring(0, 20);
    final extension = _extension(preferredFileName);
    final baseName = _safeBaseName(preferredFileName);
    final fileName = extension.isEmpty
        ? '$baseName-$digest'
        : '$baseName-$digest.$extension';
    final destination = File('${dir.path}/$fileName');

    if (!await destination.exists()) {
      await destination.writeAsBytes(bytes, flush: true);
    }
    return destination.path;
  }

  /// 仅删除 App 的 imported_photos 私有副本，绝不删除 Photos/Finder 原图。
  Future<bool> deletePrivateCopyIfUnreferenced(
    String path, {
    required Iterable<String> referencedPaths,
  }) async {
    if (path.trim().isEmpty || referencedPaths.contains(path)) return false;
    final file = File(path);
    if (!await file.exists()) return false;

    if (!await isPrivateCopyPath(path)) return false;

    await file.delete();
    return true;
  }

  Future<Directory> _photoDirectory() async {
    final resolver = _baseDirectoryResolver;
    final base = resolver != null
        ? await resolver()
        : await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/imported_photos');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static String _safeBaseName(String fileName) {
    final withoutExtension = _stripExtension(_fileName(fileName));
    final sanitized = withoutExtension
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final safe = sanitized.isEmpty ? 'photo' : sanitized;
    return safe.length <= 48 ? safe : safe.substring(0, 48);
  }

  static String _extension(String path) {
    final name = _fileName(path).toLowerCase();
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1);
  }

  static String _stripExtension(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0) return fileName;
    return fileName.substring(0, dot);
  }

  static String _fileName(String path) {
    final slash = path.lastIndexOf('/');
    final backslash = path.lastIndexOf('\\');
    final index = slash > backslash ? slash : backslash;
    return index < 0 ? path : path.substring(index + 1);
  }
}
