import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:obtainium/nexus/convert/conversion_models.dart';

class ZipEntryData {
  final String name;
  final Uint8List bytes;

  const ZipEntryData(this.name, this.bytes);
}

class SafeZip {
  static final RegExp _drivePattern = RegExp(r'^[A-Za-z]:');

  static String normalizeEntryName(String rawName) {
    if (rawName.isEmpty) {
      throw const ConversionException(
        ConversionErrorCode.unsafeArchivePath,
        'Archive contains an entry with an empty name',
      );
    }
    if (rawName.contains('\u0000')) {
      throw const ConversionException(
        ConversionErrorCode.unsafeArchivePath,
        'Archive entry name contains a null byte',
      );
    }
    final normalized = rawName.replaceAll('\\', '/');
    if (normalized.startsWith('/') || _drivePattern.hasMatch(normalized)) {
      throw ConversionException(
        ConversionErrorCode.unsafeArchivePath,
        'Archive entry has an absolute path',
        detail: rawName,
      );
    }
    final isDirectory = normalized.endsWith('/');
    final trimmed = isDirectory
        ? normalized.substring(0, normalized.length - 1)
        : normalized;
    if (trimmed.isEmpty) {
      throw ConversionException(
        ConversionErrorCode.unsafeArchivePath,
        'Archive entry has an empty path',
        detail: rawName,
      );
    }
    for (final segment in trimmed.split('/')) {
      if (segment.isEmpty || segment == '.' || segment == '..') {
        throw ConversionException(
          ConversionErrorCode.unsafeArchivePath,
          'Archive entry path escapes the archive root',
          detail: rawName,
        );
      }
    }
    return isDirectory ? '$trimmed/' : trimmed;
  }

  static List<ZipEntryData> decode(
    Uint8List bytes, {
    ZipLimits limits = const ZipLimits(),
  }) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes, verify: true);
    } catch (e) {
      throw ConversionException(
        ConversionErrorCode.invalidArchive,
        'Invalid ZIP archive',
        detail: e.toString(),
      );
    }
    final entries = <ZipEntryData>[];
    final seen = <String>{};
    var totalBytes = 0;
    var entryCount = 0;
    try {
      for (final file in archive) {
        entryCount++;
        if (entryCount > limits.maxEntries) {
          throw const ConversionException(
            ConversionErrorCode.archiveTooLarge,
            'ZIP archive has too many entries',
          );
        }
        final name = normalizeEntryName(file.name);
        if (!file.isFile || name.endsWith('/')) continue;
        if (!seen.add(name)) {
          throw ConversionException(
            ConversionErrorCode.invalidArchive,
            'ZIP archive has duplicate entries',
            detail: name,
          );
        }
        if (file.size > limits.maxEntryBytes) {
          throw ConversionException(
            ConversionErrorCode.archiveTooLarge,
            'ZIP entry is too large',
            detail: name,
          );
        }
        final content = file.content;
        if (content.length > limits.maxEntryBytes) {
          throw ConversionException(
            ConversionErrorCode.archiveTooLarge,
            'ZIP entry is too large',
            detail: name,
          );
        }
        totalBytes += content.length;
        if (totalBytes > limits.maxTotalBytes) {
          throw const ConversionException(
            ConversionErrorCode.archiveTooLarge,
            'ZIP archive expands beyond the allowed size',
          );
        }
        entries.add(ZipEntryData(name, content));
      }
    } on ConversionException {
      rethrow;
    } catch (e) {
      throw ConversionException(
        ConversionErrorCode.invalidArchive,
        'Could not read ZIP archive entry',
        detail: e.toString(),
      );
    }
    return entries;
  }

  static Uint8List encode(Iterable<ZipEntryData> entries) {
    final archive = Archive();
    final seen = <String>{};
    for (final entry in entries) {
      final name = normalizeEntryName(entry.name);
      if (name.endsWith('/')) {
        throw ConversionException(
          ConversionErrorCode.invalidArchive,
          'ZIP file entries must not end with a slash',
          detail: name,
        );
      }
      if (!seen.add(name)) {
        throw ConversionException(
          ConversionErrorCode.invalidArchive,
          'ZIP archive would contain duplicate entries',
          detail: name,
        );
      }
      archive.add(ArchiveFile.bytes(name, entry.bytes));
    }
    try {
      return ZipEncoder().encodeBytes(archive);
    } on ConversionException {
      rethrow;
    } catch (e) {
      throw ConversionException(
        ConversionErrorCode.invalidArchive,
        'Could not build ZIP archive',
        detail: e.toString(),
      );
    }
  }
}
