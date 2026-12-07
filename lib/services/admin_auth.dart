import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api.dart';

/// The host's passphrase for the admin screens (guest list, starting a
/// game). Same single-shared-passphrase model as Frawly/Imprimur, but
/// players never need it.
class AdminAuth with ChangeNotifier {
  AdminAuth({FlutterSecureStorage? storage}) : _storage = storage ?? const FlutterSecureStorage();

  // Prefixed: every app on allapcallapc.github.io shares one localStorage.
  static const _key = 'zyeux_admin_passphrase';
  static String hostKeyFor(String code) => 'zyeux_host_key_$code';

  final FlutterSecureStorage _storage;
  String? _passphrase;
  bool _loading = true;

  bool get isLoading => _loading;
  bool get isSignedIn => _passphrase != null;
  Api get api => Api(passphrase: _passphrase);

  Future<void> load() async {
    _passphrase = await _storage.read(key: _key);
    _loading = false;
    notifyListeners();
  }

  Future<bool> signIn(String passphrase) async {
    if (!await Api(passphrase: passphrase).checkPassphrase()) return false;
    await _storage.write(key: _key, value: passphrase);
    _passphrase = passphrase;
    notifyListeners();
    return true;
  }

  Future<void> signOut() async {
    await _storage.delete(key: _key);
    _passphrase = null;
    notifyListeners();
  }

  /// The host screen's key for a game, kept so reloading the TV's browser
  /// tab doesn't lose control of the game.
  Future<void> saveHostKey(String code, String hostKey) =>
      _storage.write(key: hostKeyFor(code), value: hostKey);

  Future<String?> hostKey(String code) => _storage.read(key: hostKeyFor(code));
}
