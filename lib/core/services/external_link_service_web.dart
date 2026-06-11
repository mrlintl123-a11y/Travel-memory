// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use

import 'dart:html' as html;

class ExternalLinkService {
  ExternalLinkService._();

  static Future<bool> open(String url) async {
    html.window.open(url, '_blank', 'noopener,noreferrer');
    return true;
  }
}
