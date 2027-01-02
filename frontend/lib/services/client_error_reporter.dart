import 'dart:convert';

import 'package:excellencecoachinghub/config/api_config.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

/// Sends errors users see (sign-in failures and the like) to the backend,
/// which writes them to the server log as `[CLIENT-ERROR] {...}`.
/// Fire-and-forget: never throws and never slows the screen down.
/// Never pass passwords, PINs or tokens.
class ClientErrorReporter {
  static String? _appVersion;

  static String get _platform {
    if (kIsWeb) return 'web';
    return defaultTargetPlatform.name;
  }

  static void report({
    required String source,
    required Object error,
    String? shownToUser,
    String? user,
  }) {
    _send(source, error.toString(), shownToUser, user);
  }

  static Future<void> _send(String source, String message, String? shownToUser, String? user) async {
    try {
      if (_appVersion == null) {
        try {
          final info = await PackageInfo.fromPlatform();
          _appVersion = '${info.version}+${info.buildNumber}';
        } catch (_) {
          _appVersion = 'unknown';
        }
      }
      await http
          .post(
            Uri.parse('${ApiConfig.baseUrl}/client-logs'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'source': source,
              'message': message,
              'shownToUser': shownToUser,
              'user': user,
              'platform': _platform,
              'appVersion': _appVersion,
            }),
          )
          .timeout(const Duration(seconds: 10));
    } catch (e) {
      debugPrint('ClientErrorReporter: could not send report: $e');
    }
  }
}
