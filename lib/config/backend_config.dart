/// The backend URL, baked in at build time via
/// --dart-define-from-file=env/prod.json (or staging.json/local.json).
///
/// Unlike Frawly/Imprimur, this one IS used directly: guests scan a QR code
/// and play right away, so their phones can't be asked to type a backend
/// URL first. Only the host's admin screens need the passphrase (see
/// lib/services/admin_auth.dart), and that is never baked in.
class BackendConfig {
  static const String url = String.fromEnvironment(
    'BACKEND_URL',
    defaultValue: 'http://127.0.0.1:8787',
  );

  static Uri get httpBase => Uri.parse(url);

  /// ws:// or wss:// for the same host.
  static Uri webSocket(String path, [Map<String, String>? query]) {
    final base = httpBase;
    return base.replace(
      scheme: base.scheme == 'https' ? 'wss' : 'ws',
      path: path,
      queryParameters: query,
    );
  }

  static String photoUrl(String photoId) => '$url/photos/$photoId';
}
