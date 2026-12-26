// Regression test for zuraffa_flutter#134.
//
// The withClient driver used to pass the raw request map to the seam, which
// the strict parameters['request'] seam rejects. The driver must envelope the
// request as {'request': jsonEncode(request)}, and the live path must deliver
// exactly one envelope (no double-wrap through LiveVmServiceClient).
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vm_service/vm_service.dart' as vm;
import 'package:zuraffa_flutter/zuraffa_flutter_testing.dart';

/// A strict seam: requires the envelope and rejects raw structured args.
class _StrictVmClient implements ZfaVmServiceClient {
  final List<Map<String, Object?>> envelopes = <Map<String, Object?>>[];

  @override
  Future<List<ZfaVmIsolate>> isolates() async => <ZfaVmIsolate>[
        ZfaVmIsolate(
          id: 'isolates/1',
          name: 'main',
          extensionRPCs: const <String>['ext.zuraffa.store.seed'],
        ),
      ];

  @override
  Future<Map<String, Object?>> callExtension(
    String isolateId,
    String method,
    Map<String, Object?> args,
  ) async {
    final requestJson = args['request'];
    if (requestJson is! String) {
      throw StateError(
        'strict seam: expected the envelope {"request": <json string>}, '
        'got keys ${args.keys.toString()}',
      );
    }
    final request = jsonDecode(requestJson) as Map<String, Object?>;
    envelopes.add(args);
    if (method == 'ext.zuraffa.store.seed') {
      final store = request['store'];
      if (store is! String) {
        throw StateError('strict seam: missing "store"');
      }
      return <String, Object?>{
        'store': store,
        'seeded': (request['records'] as List?)?.length ?? 0,
      };
    }
    return const <String, Object?>{};
  }

  @override
  Future<void> close() async {}
}

/// A live VM service that records the args it receives.
class _RecordingVmService extends vm.VmService {
  _RecordingVmService() : super(const Stream<Object?>.empty(), (String _) {});

  final List<Map<String, Object?>> calls = <Map<String, Object?>>[];

  @override
  Future<vm.VM> getVM() async => vm.VM(
        isolates: <vm.IsolateRef>[vm.IsolateRef(id: 'isolates/1', name: 'main')],
      );

  @override
  Future<vm.Isolate> getIsolate(String isolateId) async =>
      vm.Isolate(id: isolateId, name: 'main');

  @override
  Future<vm.Response> callServiceExtension(
    String method, {
    String? isolateId,
    Map<String, dynamic>? args,
  }) async {
    calls.add(<String, Object?>{
      'method': method,
      'args': args == null ? null : Map<String, Object?>.from(args),
    });
    final requestJson = args == null ? null : args['request'];
    final Map<String, Object?> request;
    if (requestJson is String) {
      final decoded = jsonDecode(requestJson);
      request = decoded is Map
          ? Map<String, Object?>.from(decoded)
          : const <String, Object?>{};
    } else {
      request = const <String, Object?>{};
    }
    final response = vm.Response();
    response.json = switch (method) {
      'ext.zuraffa.store.seed' => <String, Object?>{
          'store': request['store'],
          'seeded': (request['records'] as List?)?.length ?? 0,
        },
      _ => <String, Object?>{},
    };
    return response;
  }
}

void main() {
  test('withClient envelopes the request for a strict seam', () async {
    final client = _StrictVmClient();
    final driver = ZfaVmServiceE2eDriver.withClient(client);
    final result = await driver.call(
      'store.seed',
      <String, Object?>{'store': 'Listing', 'records': <Object?>[]},
    );
    expect(result['store'], 'Listing');
    expect(client.envelopes, hasLength(1));
    final envelope = client.envelopes.single;
    expect(
      envelope['request'],
      isA<String>(),
      reason: 'the driver must wrap the request as the envelope',
    );
    expect(
      jsonDecode(envelope['request'] as String)['store'],
      'Listing',
      reason: 'the envelope decodes back to the inner request',
    );
  });

  test('live path delivers exactly one envelope (no double-wrap)', () async {
    final service = _RecordingVmService();
    final client = LiveVmServiceClient(service);
    final driver = ZfaVmServiceE2eDriver.withClient(client);
    await driver.call(
      'store.seed',
      <String, Object?>{'store': 'Listing', 'records': <Object?>[]},
    );
    expect(service.calls, hasLength(1), reason: 'one VM-service call');
    final args = service.calls.single['args']! as Map<String, Object?>;
    expect(
      args['request'],
      isA<String>(),
      reason: 'the VM service receives the envelope',
    );
    final inner = jsonDecode(args['request'] as String) as Map<String, Object?>;
    expect(
      inner['store'],
      'Listing',
      reason: 'exactly one envelope decoding to the inner request (not double-wrapped)',
    );
  });
}