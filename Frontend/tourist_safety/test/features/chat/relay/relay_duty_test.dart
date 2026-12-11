import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/chat/relay/relay_duty.dart';

void main() {
  final r4 = {'a', 'b', 'c', 'd'};

  test('sender stops when half of 4 have it', () {
    expect(RelayDutyPolicy.onDuty(recipients: r4, have: {'s', 'a'}, remainingAtReceipt: null, isSender: true), isTrue);
    expect(RelayDutyPolicy.onDuty(recipients: r4, have: {'s', 'a', 'b'}, remainingAtReceipt: null, isSender: true), isFalse);
  });

  test('recipient with remaining c,d stops when one of them has it', () {
    expect(
      RelayDutyPolicy.onDuty(recipients: r4, have: {'a', 'b', 'c'}, remainingAtReceipt: {'c', 'd'}, isSender: false),
      isFalse,
    );
  });

  test('the last one relays until the last person has it', () {
    expect(
      RelayDutyPolicy.onDuty(recipients: r4, have: {'a', 'b', 'c'}, remainingAtReceipt: {'d'}, isSender: false),
      isTrue,
    );
  });

  test('complete when everyone has it', () => expect(RelayDutyPolicy.complete(r4, {'a', 'b', 'c', 'd'}), isTrue));

  test('have bits merge', () {
    final a = HaveSet(['c', 'a', 'b'])..add('a');
    final b = HaveSet(['a', 'b', 'c'])..add('c');
    a.merge(b.bits);
    expect(a.have, {'a', 'c'});
  });

  test('a big group switches to an index list', () {
    final members = [for (var i = 0; i < 100; i++) 'm${i.toString().padLeft(3, '0')}'];
    final a = HaveSet(members)..add('m007')..add('m090');
    expect(a.bits.length, 4, reason: 'two u16 indexes');
    final b = HaveSet(members)..merge(a.bits);
    expect(b.have, {'m007', 'm090'});
  });
}
