/// Sends commands (pause / resume / exit) into the running 3D lab (web view or iframe).
/// The lab answers "exit" by saving the student's work and posting an "exit" message back.
class LabCommands {
  Future<bool> Function(String type)? _sender;

  void attach(Future<bool> Function(String type) sender) => _sender = sender;
  void detach() => _sender = null;

  /// True when the lab took the command (it is loaded and running).
  Future<bool> send(String type) async {
    final s = _sender;
    if (s == null) return false;
    try {
      return await s(type);
    } catch (_) {
      return false;
    }
  }
}
