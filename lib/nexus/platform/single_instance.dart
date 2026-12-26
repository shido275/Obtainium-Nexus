import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:obtainium/core/logging/app_logger.dart';
import 'package:path_provider/path_provider.dart';

class SingleInstance {
  factory SingleInstance({
    Directory? directory,
    int port = defaultPort,
    String lockFileName = 'single_instance.lock',
  }) => SingleInstance._(directory, port, lockFileName);

  SingleInstance._(this._directory, this._port, this._lockFileName);

  static const int defaultPort = 45897;
  static final SingleInstance defaultInstance = SingleInstance();

  final Directory? _directory;
  final int _port;
  final String _lockFileName;

  static final Set<String> _activeLockPaths = <String>{};

  final StreamController<String> _commands =
      StreamController<String>.broadcast();
  RandomAccessFile? _lockFile;
  ServerSocket? _server;
  String? _lockPath;

  Stream<String> get commands => _commands.stream;

  Future<Directory> _resolveDirectory() async {
    final existing = _directory;
    if (existing != null) {
      await existing.create(recursive: true);
      return existing;
    }
    return getApplicationSupportDirectory();
  }

  Future<bool> ensurePrimary(List<String> args) async {
    RandomAccessFile? lockFile;
    try {
      final directory = await _resolveDirectory();
      final file = File(
        '${directory.path}${Platform.pathSeparator}$_lockFileName',
      );
      if (_activeLockPaths.contains(file.path)) {
        await _sendToPrimary(args);
        return false;
      }
      lockFile = await file.open(mode: FileMode.write);
      try {
        await lockFile.lock(FileLock.exclusive);
      } catch (_) {
        await lockFile.close();
        await _sendToPrimary(args);
        return false;
      }
      _lockFile = lockFile;
      _lockPath = file.path;
      _activeLockPaths.add(file.path);
      await _startServer();
      return true;
    } catch (e) {
      try {
        await lockFile?.close();
      } catch (_) {}
      AppLogger.warn('Single-instance check failed; continuing startup: $e');
      return true;
    }
  }

  Future<void> _startServer() async {
    try {
      final server = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        _port,
        shared: true,
      );
      _server = server;
      server.listen((socket) {
        final chunks = <int>[];
        socket.listen(
          chunks.addAll,
          onDone: () {
            final message = utf8.decode(chunks, allowMalformed: true);
            if (message.isNotEmpty) _commands.add(message);
            socket.destroy();
          },
          onError: (_) => socket.destroy(),
          cancelOnError: true,
        );
      });
    } catch (e) {
      AppLogger.warn('Could not open single-instance command channel: $e');
    }
  }

  Future<void> _sendToPrimary(List<String> args) async {
    try {
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        _port,
        timeout: const Duration(milliseconds: 750),
      );
      socket.write(args.join('\n'));
      await socket.flush();
      await socket.close();
    } catch (e) {
      AppLogger.warn('Could not forward arguments to running instance: $e');
    }
  }

  Future<void> dispose() async {
    await _server?.close();
    _server = null;
    try {
      await _lockFile?.unlock();
      await _lockFile?.close();
    } catch (_) {}
    _lockFile = null;
    final lockPath = _lockPath;
    if (lockPath != null) _activeLockPaths.remove(lockPath);
    _lockPath = null;
  }
}
