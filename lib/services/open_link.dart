import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:url_launcher/url_launcher.dart';

const _browser = MethodChannel('dunn_record_keeping/browser');

/// Opens [uri]. On the Mac, web pages open in Google Chrome when it's
/// installed (where the business Google account is signed in), else in
/// the default browser. Email, phone and other links, and everything on
/// the phone, open as usual. False if nothing could open it.
Future<bool> openLink(
  Uri uri, {
  LaunchMode mode = LaunchMode.platformDefault,
}) async {
  if (!kIsWeb &&
      Platform.isMacOS &&
      (uri.scheme == 'http' || uri.scheme == 'https')) {
    try {
      final opened = await _browser.invokeMethod<bool>(
        'openInChrome',
        uri.toString(),
      );
      if (opened ?? false) return true;
    } catch (_) {
      // No Chrome, or it couldn't be asked: the default browser instead.
    }
  }
  return launchUrl(uri, mode: mode);
}
