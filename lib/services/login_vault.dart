import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

typedef SavedLogin = ({String username, String password});

/// Keeps your Instagram login in the iOS Keychain / Android Keystore and only
/// hands it out after Face ID (or fingerprint / device passcode).
class LoginVault {
  static const _storage = FlutterSecureStorage();
  static const _kUser = 'ig_username';
  static const _kPass = 'ig_password';
  final _auth = LocalAuthentication();

  Future<SavedLogin?> read() async {
    final u = await _storage.read(key: _kUser);
    final p = await _storage.read(key: _kPass);
    if (u == null || p == null) return null;
    return (username: u, password: p);
  }

  Future<void> save(String username, String password) async {
    await _storage.write(key: _kUser, value: username);
    await _storage.write(key: _kPass, value: password);
  }

  Future<void> clear() async {
    await _storage.delete(key: _kUser);
    await _storage.delete(key: _kPass);
  }

  Future<bool> authenticate(String reason) async {
    try {
      if (!await _auth.isDeviceSupported()) return false;
      return await _auth.authenticate(
        localizedReason: reason,
        persistAcrossBackgrounding: true,
      );
    } on LocalAuthException catch (e) {
      debugPrint('Face ID failed: ${e.code} ${e.description}');
      return false;
    } on PlatformException catch (e) {
      debugPrint('Face ID failed: ${e.code} ${e.message}');
      return false;
    }
  }
}
