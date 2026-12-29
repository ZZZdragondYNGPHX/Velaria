import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

typedef PickedDocument = ({String path, String name});

/// 文件导出异常（纯 Dart，零外部 SDK 耦合）。
class DocumentExportException implements Exception {
  const DocumentExportException({required this.code, required this.message});

  final String code;
  final String message;

  @override
  String toString() => 'DocumentExportException($code): $message';
}

/// Android / 跨平台文档导出与 SAF 流式导入通道辅助。
abstract final class DocumentExport {
  static const _channel = MethodChannel('app.velaria/files');
  static const int defaultMaxPickBytes = 300 * 1024 * 1024;

  static Future<Directory> createTempExportDirectory() async =>
      (await getTemporaryDirectory()).createTemp('velaria-export-');

  static Future<PickedDocument?> pickDocument({
    int maxBytes = defaultMaxPickBytes,
  }) async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'pickDocument',
        {'maxBytes': maxBytes},
      );
      if (raw == null) return null;
      final path = raw['path'];
      final name = raw['name'];
      if (path is! String || path.isEmpty) {
        throw const DocumentExportException(
          code: 'file.pick',
          message: '无法读取所选文件，请重试。',
        );
      }
      return (path: path, name: name is String ? name : '');
    } on PlatformException catch (error) {
      throw DocumentExportException(
        code: error.code,
        message: error.message ?? '无法读取所选文件，请重试。',
      );
    }
  }

  static Future<bool> saveArchive(
    String path,
    String name, {
    String suffix = 'vela',
  }) => saveFile(path, name, suffix, 'saveArchive');

  static Future<bool> saveFile(
    String path,
    String name,
    String suffix,
    String method, {
    String? mime,
  }) async {
    final stem = name.replaceAll(RegExp(r'[\\/\r\n\x00]'), '_').runes.take(80);
    try {
      return await _channel.invokeMethod<bool>(method, {
            'path': path,
            'mime': ?mime,
            'name': '${String.fromCharCodes(stem)}.$suffix',
          }) ??
          false;
    } on PlatformException catch (error) {
      throw DocumentExportException(
        code: error.code,
        message: error.message ?? '文件暂时无法保存，请重试。',
      );
    }
  }
}
