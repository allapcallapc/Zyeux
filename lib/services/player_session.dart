import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// What a player's phone remembers about a game, so a reload, a locked
/// screen or a dropped Wi-Fi connection rejoins as the same player (same
/// name, same score) instead of a new one.
class PlayerSession {
  PlayerSession({FlutterSecureStorage? storage}) : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static String _tokenKey(String code) => 'zyeux_player_token_$code';
  static String _nameKey(String code) => 'zyeux_player_name_$code';

  Future<({String? token, String? name})> read(String code) async => (
        token: await _storage.read(key: _tokenKey(code)),
        name: await _storage.read(key: _nameKey(code)),
      );

  Future<void> saveName(String code, String name) => _storage.write(key: _nameKey(code), value: name);

  Future<void> saveToken(String code, String token) =>
      _storage.write(key: _tokenKey(code), value: token);

  Future<void> forget(String code) async {
    await _storage.delete(key: _tokenKey(code));
    await _storage.delete(key: _nameKey(code));
  }
}
