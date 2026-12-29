import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../platform/document_export.dart';
import '../../state/app_controller.dart';
import '../../state/models.dart';
import 'authoring_fields.dart';

typedef PickedPackagePath = ({
  String path,
  Future<void> Function()? cleanup,
});

@visibleForTesting
bool? debugForceAndroidDocumentPicker;

String formatPackageBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

Future<PickedPackagePath?> pickLocalPackageFile({
  required String label,
  required String extension,
  required String invalidMessage,
  int maxBytes = DocumentExport.defaultMaxPickBytes,
}) async {
  final useAndroidSaf = debugForceAndroidDocumentPicker ?? Platform.isAndroid;
  if (useAndroidSaf) {
    final picked = await DocumentExport.pickDocument(maxBytes: maxBytes);
    if (picked == null) return null;
    Future<void> cleanup() async {
      try {
        await File(picked.path).delete();
      } on PathNotFoundException {
        // 已被清理时静默忽略。
      }
    }

    final name = (picked.name.isNotEmpty ? picked.name : picked.path)
        .toLowerCase();
    if (!name.endsWith('.$extension')) {
      await cleanup();
      throw FormatException(invalidMessage);
    }
    return (path: picked.path, cleanup: cleanup);
  }

  final file = await openFile(
    acceptedTypeGroups: [
      XTypeGroup(
        label: label,
        extensions: [extension],
        mimeTypes: const ['application/octet-stream', '*/*'],
      ),
    ],
  );
  if (file == null) return null;
  final name = (file.name.isNotEmpty ? file.name : file.path).toLowerCase();
  if (!name.endsWith('.$extension')) {
    throw FormatException(invalidMessage);
  }
  final path = file.path;
  if (path.isNotEmpty &&
      !path.startsWith('content://') &&
      File(path).existsSync()) {
    return (path: path, cleanup: null);
  }
  final dir = await Directory.systemTemp.createTemp('velaria-import-');
  try {
    final tempFile = File('${dir.path}/package.$extension');
    final sink = tempFile.openWrite();
    var totalBytes = 0;
    try {
      await for (final chunk in file.openRead()) {
        totalBytes += chunk.length;
        if (totalBytes > maxBytes) {
          throw FormatException(
            '文件超过上限（${formatPackageBytes(maxBytes)}）',
          );
        }
        sink.add(chunk);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    return (
      path: tempFile.path,
      cleanup: () async {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      },
    );
  } catch (_) {
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    rethrow;
  }
}

Future<PickedPackagePath?> pickScenarioPackagePath() => pickLocalPackageFile(
  label: 'Velaria 剧本包',
  extension: 'vela',
  invalidMessage: '请选择 .vela 剧本包',
);

Future<String?> readScenarioHtmlFile() async {
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'HTML',
        extensions: ['html', 'htm'],
        mimeTypes: ['text/html'],
      ),
    ],
  );
  if (file == null) return null;
  if (await file.length() > 4 * 1024 * 1024) {
    throw const FormatException('HTML 超过 4 MiB');
  }
  return file.readAsString();
}

Future<({String name, Uint8List bytes})?> readScenarioJsonFile() async {
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'JSON 数据表',
        extensions: ['json'],
        mimeTypes: ['application/json'],
      ),
    ],
  );
  if (file == null) return null;
  final fileName = file.name.isNotEmpty ? file.name : file.path;
  final lower = fileName.toLowerCase();
  if (!lower.endsWith('.json')) {
    throw const FormatException('请选择 .json 数据文件');
  }
  final length = await file.length();
  if (length == 0 || length > 16 * 1024 * 1024) {
    throw const FormatException('JSON 文件须在 16 MiB 以内且不为空');
  }
  final bytes = await file.readAsBytes();
  try {
    jsonDecode(utf8.decode(bytes));
  } catch (_) {
    throw const FormatException('JSON 格式无效');
  }
  final base = fileName.split(RegExp(r'[/\\]')).last;
  final stem = base.replaceFirst(RegExp(r'\.json$', caseSensitive: false), '');
  return (name: stem, bytes: bytes);
}

Future<({String name, Uint8List bytes})?> readScenarioScriptFile() async {
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'JavaScript 脚本',
        extensions: ['js', 'mjs'],
        mimeTypes: ['text/javascript', 'application/javascript'],
      ),
    ],
  );
  if (file == null) return null;
  final fileName = file.name.isNotEmpty ? file.name : file.path;
  final lower = fileName.toLowerCase();
  if (!lower.endsWith('.js') && !lower.endsWith('.mjs')) {
    throw const FormatException('请选择 .js 脚本文件');
  }
  final length = await file.length();
  if (length == 0 || length > 2 * 1024 * 1024) {
    throw const FormatException('脚本文件须在 2 MiB 以内且不为空');
  }
  final bytes = await file.readAsBytes();
  try {
    utf8.decode(bytes);
  } catch (_) {
    throw const FormatException('脚本必须为 UTF-8 编码');
  }
  final base = fileName.split(RegExp(r'[/\\]')).last;
  final stem = base.replaceFirst(
    RegExp(r'\.m?js$', caseSensitive: false),
    '',
  );
  return (name: stem, bytes: bytes);
}

Future<void> exportDraft(
  BuildContext context,
  LibraryController lib,
  Scenario draft, {
  String? scenarioId,
}) async {
  final stem = String.fromCharCodes(
    draft.title
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
        .runes
        .take(70),
  );
  final name = stem.isEmpty ? '剧本' : stem;
  final useId = scenarioId != null && scenarioId.isNotEmpty;
  if (Platform.isAndroid) {
    final dir = await DocumentExport.createTempExportDirectory();
    try {
      final tempPath = '${dir.path}/pack.vela';
      await lib.exportScenarioPackage(
        outputPath: tempPath,
        scenarioId: useId ? scenarioId : null,
        scenario: useId ? null : draft,
      );
      if (!await DocumentExport.saveFile(
        tempPath,
        name,
        'vela',
        'saveDeviceFile',
        mime: 'application/octet-stream',
      )) {
        return;
      }
    } finally {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    }
  } else {
    final target = await getSaveLocation(
      suggestedName: '$name.vela',
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Velaria 剧本包', extensions: ['vela']),
      ],
    );
    if (target == null) return;
    await lib.exportScenarioPackage(
      outputPath: target.path,
      scenarioId: useId ? scenarioId : null,
      scenario: useId ? null : draft,
    );
  }
  if (context.mounted) feedback(context, '已导出 .vela');
}
