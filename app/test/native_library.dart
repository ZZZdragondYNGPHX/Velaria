import 'dart:io';

import 'package:path/path.dart' as p;

String nativeTestLibraryPath() {
  final env = Platform.environment;
  final override = env['VELARIA_NATIVE_LIBRARY'] ?? env['VELARIA_NATIVE_LIB'];
  if (override != null && override.isNotEmpty) return override;

  var root = Directory.current;
  while (!File(p.join(root.path, 'app', 'pubspec.yaml')).existsSync() ||
      !File(p.join(root.path, 'Cargo.toml')).existsSync()) {
    if (root.parent.path == root.path) {
      throw StateError('请在 Velaria 仓库内运行测试或设置 VELARIA_NATIVE_LIBRARY');
    }
    root = root.parent;
  }
  return p.join(
    env['VELARIA_BUILD'] ?? p.join(root.parent.path, 'VelariaBuild'),
    'backend-target',
    'debug',
    'libnative_adapter.so',
  );
}
