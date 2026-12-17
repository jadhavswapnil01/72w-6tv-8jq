import 'package:flutter_test/flutter_test.dart';
import 'package:tourist_safety/features/emergency/profile_change_card.dart';

void main() {
  final contacts = [
    {'name': 'Asha Rao', 'phone_number': '+91 98765 43210', 'relationship': 'Mother'},
    {'name': 'Dev', 'phone_number': '9123456789', 'relationship': 'Friend'},
  ];

  test('adds a new contact and a health note, keeps the rest', () {
    final out = applyProfileEdits(contacts, ['Asthma'], const [
      ProfileEdit(add: true, contact: true, name: 'Ravi Kumar', phone: '+919811122233', relation: 'brother'),
      ProfileEdit(add: true, contact: false, text: 'Penicillin allergy'),
    ]);
    expect(out.contacts.map((c) => c['name']), ['Asha Rao', 'Dev', 'Ravi Kumar']);
    expect(out.health, ['Asthma', 'Penicillin allergy']);
    expect(out.missing, isEmpty);
  });

  test('the same number written differently updates instead of duplicating', () {
    final out = applyProfileEdits(contacts, const [], const [
      ProfileEdit(add: true, contact: true, name: 'Amma', phone: '09876543210'),
    ]);
    expect(out.contacts, hasLength(2));
    expect(out.contacts.first['name'], 'Amma');
    expect(out.contacts.first['relationship'], 'Mother');
  });

  test('removes by name or number, reports what it could not find', () {
    final out = applyProfileEdits(contacts, ['Asthma', 'Diabetes'], const [
      ProfileEdit(add: false, contact: true, name: 'dev'),
      ProfileEdit(add: false, contact: true, name: 'Nobody'),
      ProfileEdit(add: false, contact: false, text: 'diabetes'),
    ]);
    expect(out.contacts.map((c) => c['name']), ['Asha Rao']);
    expect(out.health, ['Asthma']);
    expect(out.missing, ['Nobody']);
  });

  test('does not change the lists it was given (Undo restores them)', () {
    final before = [for (final c in contacts) Map<String, dynamic>.of(c)];
    applyProfileEdits(before, ['Asthma'], const [ProfileEdit(add: false, contact: true, name: 'Asha Rao')]);
    expect(before, hasLength(2));
  });
}
