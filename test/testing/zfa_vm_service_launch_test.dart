// Hand-written lifecycle coverage for the emitted VM-service E2E driver.
//
// `lib/` is emitter output and byte-locked by `zfa self-host verify --strict`,
// so `ZfaVmServiceE2eDriver.launch` cannot be given an injectable process or
// client seam from this repository. These tests drive the real `Process.start`
// path with a tiny fake `flutter` executable and a loopback VM-service
// WebSocket: the success + close path, the exit-before-URI error, and the
// timeout/cleanup path.
// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zuraffa_flutter/zuraffa_flutter_testing.dart';

/// Polls [condition] until it holds, failing after [timeout].
Future<void> _eventually(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('condition did not become true within $timeout');
    }
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

Future<String> _makeExecutable(Directory dir, String body) async {
  final file = File('${dir.path}/fake_flutter.sh');
  file.writeAsStringSync('#!/bin/sh\n$body');
  final result = await Process.run('chmod', <String>['+x', file.path]);
  if (result.exitCode != 0) {
    fail('chmod failed: ${result.stderr}');
  }
  return file.path;
}

/// Kills the pid a fake script recorded, if it is still alive.
void _killRecordedPid(String pidFile) {
  final file = File(pidFile);
  if (!file.existsSync()) return;
  final pid = int.tryParse(file.readAsStringSync().trim());
  if (pid == null) return;
  try {
    Process.killPid(pid, ProcessSignal.sigkill);
  } on ProcessException {
    // Already gone.
  }
}

/// A loopback WebSocket that answers the three VM-service RPCs the launch
/// success test drives: `getVM`, `getIsolate` (success and RPCError) and the
/// `ext.zuraffa.describe` extension.
final class _FakeVmService {
  _FakeVmService._(this._server, {required this.noFlutterIsolates});

  final HttpServer _server;

  final bool noFlutterIsolates;

  StreamSubscription<HttpRequest>? _subscription;

  final List<WebSocket> _sockets = <WebSocket>[];

  final Completer<void> connected = Completer<void>();

  final Completer<void> closed = Completer<void>();

  int get port => _server.port;

  Uri get vmServiceUri => Uri.parse('http://127.0.0.1:$port/token=/');

  static Future<_FakeVmService> start({bool noFlutterIsolates = false}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = _FakeVmService._(server, noFlutterIsolates: noFlutterIsolates);
    fake._subscription = server.listen(fake._handle);
    return fake;
  }

  Future<void> _handle(HttpRequest request) async {
    final socket = await WebSocketTransformer.upgrade(request);
    _sockets.add(socket);
    if (!connected.isCompleted) connected.complete();
    socket.listen(
      (Object? message) {
        if (message is! String) return;
        final decoded = jsonDecode(message) as Map<String, Object?>;
        final id = decoded['id'];
        final method = decoded['method'] as String?;
        final rawParams = decoded['params'];
        // The dev.66 driver wraps each service-extension call as
        // {'request': jsonEncode(args)}; the extension decodes that wrapper
        // before handling, so mirror it here. Flat params still pass through.
        final base = rawParams is Map
            ? rawParams.cast<String, Object?>()
            : const <String, Object?>{};
        final params = base.containsKey('request') && base['request'] is String
            ? (jsonDecode(base['request'] as String) as Map)
                  .cast<String, Object?>()
            : base;
        socket.add(jsonEncode(_response(id, method, params)));
      },
      onDone: () {
        if (!closed.isCompleted) closed.complete();
      },
    );
  }

  Map<String, Object?> _response(
    Object? id,
    String? method,
    Map<String, Object?> params,
  ) {
    if (method == 'getVM') {
      return <String, Object?>{
        'jsonrpc': '2.0',
        'id': id,
        'result': <String, Object?>{
          'type': 'VM',
          'name': 'vm',
          'isolates': noFlutterIsolates
              ? <Object?>[]
              : <Object?>[
                  <String, Object?>{
                    'type': '@Isolate',
                    'id': 'isolates/1',
                    'name': 'main',
                    'isSystemIsolate': false,
                  },
                  <String, Object?>{
                    'type': '@Isolate',
                    'id': 'isolates/2',
                    'name': 'vm-service',
                    'isSystemIsolate': true,
                  },
                ],
        },
      };
    }
    if (method == 'getIsolate') {
      if (params['isolateId'] == 'isolates/1') {
        return <String, Object?>{
          'jsonrpc': '2.0',
          'id': id,
          'result': <String, Object?>{
            'type': 'Isolate',
            'id': 'isolates/1',
            'name': 'main',
            'extensionRPCs': <String>['ext.zuraffa.describe'],
          },
        };
      }
      return <String, Object?>{
        'jsonrpc': '2.0',
        'id': id,
        'error': <String, Object?>{
          'code': -32601,
          'message': 'method not found',
        },
      };
    }
    if (method == 'ext.zuraffa.describe') {
      // The real contract wraps the extension args in a `request` JSON
      // string and the answer echoes them alongside the isolate id, so
      // unwrap both instead of echoing the raw envelope.
      final requestRaw = params['request'];
      final request = requestRaw is String
          ? (jsonDecode(requestRaw) as Map<String, Object?>)
          : const <String, Object?>{};
      return <String, Object?>{
        'jsonrpc': '2.0',
        'id': id,
        'result': <String, Object?>{
          'type': 'Response',
          'route': '/',
          'method': method,
          'params': <String, Object?>{
            ...request,
            if (params['isolateId'] != null) 'isolateId': params['isolateId'],
          },
        },
      };
    }
    return <String, Object?>{
      'jsonrpc': '2.0',
      'id': id,
      'error': <String, Object?>{'code': -32601, 'message': 'method not found'},
    };
  }

  Future<void> close() async {
    for (final socket in _sockets) {
      await socket.close();
    }
    await _subscription?.cancel();
    await _server.close(force: true);
  }
}

void main() {
  test(
    'launch attaches to the VM service, forwards output and closes',
    () async {
      final dir = await Directory.systemTemp.createTemp('zfa_launch_ok_');
      final argsFile = '${dir.path}/args.txt';
      final pidFile = '${dir.path}/pid.txt';
      final killFile = '${dir.path}/killed.txt';
      addTearDown(() async {
        _killRecordedPid(pidFile);
        await dir.delete(recursive: true);
      });
      final fake = await _FakeVmService.start();
      addTearDown(fake.close);

      final script = await _makeExecutable(dir, '''
printf '%s\\n' "\$@" > "$argsFile"
echo \$\$ > "$pidFile"
printf 'stderr noise   \\n' >&2
trap 'printf "%s\\n" killed > "$killFile"; exit 0' TERM
sleep 0.1
printf 'A Dart VM Service on Linux is available at: ${fake.vmServiceUri}\\n'
while true; do sleep 0.05; done
''');
      final outputs = <String>[];

      final driver = await ZfaVmServiceE2eDriver.launch(
        executable: script,
        device: 'linux',
        arguments: <String>['--target', 'lib/main.dart', '--flavor', 'dev'],
        timeout: const Duration(seconds: 10),
        onOutput: outputs.add,
      );

      expect(File(argsFile).readAsLinesSync(), <String>[
        'run',
        '-d',
        'linux',
        '--target',
        'lib/main.dart',
        '--flavor',
        'dev',
      ]);
      await _eventually(() => outputs.contains('stderr noise'));
      await _eventually(
        () => outputs.any(
          (line) => line.startsWith('A Dart VM Service on Linux is available'),
        ),
      );

      final described = await driver.call('describe', const <String, Object?>{
        'scope': 'launch',
      });
      expect(described['route'], '/');
      expect(described['method'], 'ext.zuraffa.describe');
      final params = described['params'];
      expect(params, isA<Map<Object?, Object?>>());
      expect((params! as Map<Object?, Object?>)['isolateId'], 'isolates/1');
      expect((params as Map<Object?, Object?>)['scope'], 'launch');

      await driver.close();
      await _eventually(() => File(killFile).existsSync());
      await fake.closed.future.timeout(const Duration(seconds: 5));
      // Let the killed process's exit handler run; a guarded one is a no-op.
      await Future<void>.delayed(const Duration(milliseconds: 100));
    },
  );

  test('launch reports a process exit before the VM service URI', () async {
    final dir = await Directory.systemTemp.createTemp('zfa_launch_exit_');
    addTearDown(() => dir.delete(recursive: true));
    final script = await _makeExecutable(dir, '''
printf 'bannerless line\\n'
printf 'stderr before exit   \\n' >&2
sleep 0.2
exit 3
''');
    final outputs = <String>[];

    await expectLater(
      ZfaVmServiceE2eDriver.launch(
        executable: script,
        timeout: const Duration(seconds: 5),
        onOutput: outputs.add,
      ),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('exited with 3'),
        ),
      ),
    );
    await _eventually(() => outputs.contains('bannerless line'));
    await _eventually(() => outputs.contains('stderr before exit'));
  });

  test(
    'connect uses its default timeout and attaches to the VM service',
    () async {
      final fake = await _FakeVmService.start();
      addTearDown(fake.close);

      final driver = await ZfaVmServiceE2eDriver.connect(fake.vmServiceUri);
      final described = await driver.call('describe');
      expect(described['route'], '/');

      await driver.close();
      await fake.closed.future.timeout(const Duration(seconds: 5));
    },
  );

  test('connect surfaces the no-Flutter-isolate diagnostic', () async {
    final fake = await _FakeVmService.start(noFlutterIsolates: true);
    addTearDown(fake.close);
    final driver = await ZfaVmServiceE2eDriver.connect(fake.vmServiceUri);

    try {
      await expectLater(
        driver.call('describe'),
        throwsA(
          isA<ZfaE2eUnavailable>().having(
            (error) => error.fixHint,
            'fixHint',
            allOf(contains('ext.zuraffa.*'), contains('ext.flutter.*')),
          ),
        ),
      );
    } finally {
      await driver.close();
    }
    await fake.closed.future.timeout(const Duration(seconds: 5));
  });

  test('zfaVmServiceWebSocketUri completes a path without trailing slash', () {
    expect(
      zfaVmServiceWebSocketUri(Uri.parse('http://127.0.0.1:1234/abc='))
          .toString(),
      'ws://127.0.0.1:1234/abc=/ws',
    );
    expect(
      zfaVmServiceWebSocketUri(Uri.parse('ws://127.0.0.1:1234/abc='))
          .toString(),
      'ws://127.0.0.1:1234/abc=/ws',
    );
  });

  test('selectMainFlutterIsolate skips kernel-worker service isolates', () {
    expect(
      selectMainFlutterIsolate(const <ZfaVmIsolate>[
        ZfaVmIsolate(id: 'isolates/1', name: 'kernel-worker'),
        ZfaVmIsolate(id: 'isolates/2', name: 'app'),
      ]),
      'isolates/2',
    );
  });

  test('launch times out and cleans the process up', () async {
    final dir = await Directory.systemTemp.createTemp('zfa_launch_timeout_');
    final pidFile = '${dir.path}/pid.txt';
    final killFile = '${dir.path}/killed.txt';
    addTearDown(() async {
      _killRecordedPid(pidFile);
      await dir.delete(recursive: true);
    });
    final script = await _makeExecutable(dir, '''
trap 'printf "%s\\n" killed > "$killFile"; exit 0' TERM
echo \$\$ > "$pidFile"
printf 'no banner here\\n'
while true; do sleep 0.05; done
''');
    final outputs = <String>[];

    await expectLater(
      ZfaVmServiceE2eDriver.launch(
        executable: script,
        timeout: const Duration(seconds: 2),
        onOutput: outputs.add,
      ),
      throwsA(isA<TimeoutException>()),
    );
    await _eventually(() => outputs.contains('no banner here'));
    await _eventually(() => File(pidFile).existsSync());
    await _eventually(() => File(killFile).existsSync());
  });
}
