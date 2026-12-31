import 'package:test/test.dart';
import 'package:zuraffa_core/durable.dart';
import 'package:zuraffa_background_platform_interface/zuraffa_background_platform_interface.dart';

/// A well-formed wire map for [BackgroundScheduleDesc], built from the enum so
/// the valid index stays correct if the enum gains members.
Map<String, Object?> _validMap() => <String, Object?>{
  'id': 't1',
  'taskName': 'work',
  'intervalMs': 1000,
  'initialDelayMs': 0,
  'requiresNetwork': false,
  'requiresUnmetered': true,
  'requiresCharging': false,
  'backoffPolicy':
      ZfaBackgroundBackoffPolicy.values.indexOf(ZfaBackgroundBackoffPolicy.exponential),
};

/// Asserts [BackgroundScheduleDesc.fromMap] rejects [map] with a [FormatException]
/// whose message names [field] — the fail-closed, exact-field-context contract.
void expectFormatException(Map<String, Object?> map, String field) {
  expect(
    () => BackgroundScheduleDesc.fromMap(map),
    throwsA(
      isA<FormatException>().having(
        (FormatException e) => e.message,
        'message',
        contains(field),
      ),
    ),
    reason: 'fromMap must reject a malformed "$field" with a FormatException '
        'naming the field, not a TypeError/RangeError',
  );
}

void main() {
  group(
    'BackgroundScheduleDesc.fromMap — valid input (negative control)',
    () {
      test('round-trips a well-formed document', () {
        final desc = BackgroundScheduleDesc.fromMap(_validMap());
        expect(desc.id, 't1');
        expect(desc.taskName, 'work');
        expect(desc.interval, const Duration(milliseconds: 1000));
        expect(desc.initialDelay, Duration.zero);
        expect(desc.requiresNetwork, isFalse);
        expect(desc.requiresUnmetered, isTrue);
        expect(desc.requiresCharging, isFalse);
        expect(desc.backoffPolicy, ZfaBackgroundBackoffPolicy.exponential);
      });

      test('tolerates unknown extra keys without rejecting them', () {
        final map = _validMap()..['futureKey'] = 'ignored';
        final desc = BackgroundScheduleDesc.fromMap(map);
        expect(desc.id, 't1');
        expect(desc.backoffPolicy, ZfaBackgroundBackoffPolicy.exponential);
      });
    },
  );

  group(
    'BackgroundScheduleDesc.fromMap — malformed keys throw FormatException',
    () {
      test('missing id', () {
        final map = _validMap()..remove('id');
        expectFormatException(map, 'id');
      });

      test('null id', () {
        final map = _validMap()..['id'] = null;
        expectFormatException(map, 'id');
      });

      test('wrong-typed id (int)', () {
        final map = _validMap()..['id'] = 7;
        expectFormatException(map, 'id');
      });

      test('missing taskName', () {
        final map = _validMap()..remove('taskName');
        expectFormatException(map, 'taskName');
      });

      test('wrong-typed taskName (bool)', () {
        final map = _validMap()..['taskName'] = true;
        expectFormatException(map, 'taskName');
      });

      test('wrong-typed intervalMs (String)', () {
        final map = _validMap()..['intervalMs'] = '1000';
        expectFormatException(map, 'intervalMs');
      });

      test('wrong-typed initialDelayMs (bool)', () {
        final map = _validMap()..['initialDelayMs'] = false;
        expectFormatException(map, 'initialDelayMs');
      });

      test('wrong-typed requiresNetwork (String)', () {
        final map = _validMap()..['requiresNetwork'] = 'false';
        expectFormatException(map, 'requiresNetwork');
      });

      test('wrong-typed requiresUnmetered (int)', () {
        final map = _validMap()..['requiresUnmetered'] = 1;
        expectFormatException(map, 'requiresUnmetered');
      });

      test('wrong-typed requiresCharging (null)', () {
        final map = _validMap()..['requiresCharging'] = null;
        expectFormatException(map, 'requiresCharging');
      });

      test('out-of-range backoffPolicy (== values.length)', () {
        final map = _validMap()
          ..['backoffPolicy'] = ZfaBackgroundBackoffPolicy.values.length;
        expectFormatException(map, 'backoffPolicy');
      });

      test('negative backoffPolicy (-1)', () {
        final map = _validMap()..['backoffPolicy'] = -1;
        expectFormatException(map, 'backoffPolicy');
      });

      test('wrong-typed backoffPolicy (String)', () {
        final map = _validMap()..['backoffPolicy'] = 'exponential';
        expectFormatException(map, 'backoffPolicy');
      });

      test('missing backoffPolicy', () {
        final map = _validMap()..remove('backoffPolicy');
        expectFormatException(map, 'backoffPolicy');
      });
    },
  );
}