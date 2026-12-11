/// What kind of emergency an SOS is (design D3 wire codes 0 to 6).
enum SosKind {
  general('Emergency'),
  medical('Medical emergency'),
  accident('Accident'),
  harassment('Harassment'),
  lost('Lost'),
  fire('Fire'),
  disaster('Disaster');

  const SosKind(this.label);

  final String label;

  int get code => index;

  /// Unknown codes (a newer sender) read as a general emergency.
  static SosKind fromCode(int? code) =>
      code != null && code >= 0 && code < values.length ? values[code] : SosKind.general;
}

/// The mesh keys are not on this phone yet: it has never synced them while signed in and online.
class MeshNotReadyException implements Exception {
  const MeshNotReadyException(this.message);

  final String message;

  @override
  String toString() => message;
}
