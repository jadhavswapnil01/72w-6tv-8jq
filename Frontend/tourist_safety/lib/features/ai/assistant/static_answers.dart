/// Answers that need no model and no internet: the few things a traveller must always be able to
/// read. Used only when the phone is offline (or the server failed) and no offline model is
/// installed, so the assistant is never completely silent in an emergency.
abstract final class StaticAnswers {
  static final _emergency = RegExp(
    r'(emergency|helpline|police|ambulance|fire brigade|sos|112|number|नंबर|आपातकाल)',
    caseSensitive: false,
  );

  static const emergencyNumbers = '''
**Emergency numbers in India**

- **112**: all emergencies (police, fire, ambulance), works from any phone
- **100**: police
- **101**: fire
- **108**: emergency ambulance (102 in some states)
- **1091**: women's helpline
- **1098**: child helpline
- **1363**: Ministry of Tourism, 24x7 tourist helpline

You can also hold the SOS button in this app: it alerts your contacts and, with no internet, nearby phones running Saarthi.''';

  /// A canned answer for [question], or null.
  static String? match(String question) {
    final q = question.toLowerCase();
    if (q.length < 80 && _emergency.hasMatch(q)) return emergencyNumbers;
    return null;
  }
}
