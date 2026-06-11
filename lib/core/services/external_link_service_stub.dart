import 'package:flutter/services.dart';

class ExternalLinkService {
  ExternalLinkService._();

  static Future<bool> open(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    return false;
  }
}
