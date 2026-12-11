import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/core/net/outbox_net_guard.dart';

void main() {
  late DateTime t;
  late OutboxNetGuard g;

  setUp(() {
    t = DateTime(2026, 12, 9, 12);
    g = OutboxNetGuard(now: () => t);
  });

  void wait(int seconds) => t = t.add(Duration(seconds: seconds));

  test('two failures within 20 s block for 60 s', () {
    g.failed();
    wait(19);
    g.failed();
    expect(g.blocked, isTrue);
    wait(59);
    expect(g.blocked, isTrue);
    wait(2);
    expect(g.blocked, isFalse);
  });

  test('failures 21 s apart do not block', () {
    g.failed();
    wait(21);
    g.failed();
    expect(g.blocked, isFalse);
  });

  test('a success clears earlier failures', () {
    g.failed();
    g.succeeded();
    g.failed();
    expect(g.blocked, isFalse);
  });

  test('a success while blocked unblocks at once', () {
    g.failed();
    g.failed();
    g.succeeded();
    expect(g.blocked, isFalse);
  });
}
