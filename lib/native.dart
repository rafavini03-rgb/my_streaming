import 'dart:io';

import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// Pontes com o sistema (android/.../MainActivity.kt).
class Native {
  static const _ch = MethodChannel('meu_streaming/native');

  static Future<void> castStarted(String title, String tv) async {
    if (Platform.isAndroid) await _ch.invokeMethod('castStart', {'title': title, 'tv': tv});
  }

  static Future<void> castStopped() async {
    if (Platform.isAndroid) await _ch.invokeMethod('castStop');
  }

  static Future<void> downloadStarted(String title) async {
    if (Platform.isAndroid) await _ch.invokeMethod('downloadStart', {'title': title});
  }

  static Future<void> downloadStopped() async {
    if (Platform.isAndroid) await _ch.invokeMethod('downloadStop');
  }

  /// Verdadeiro nos dados móveis ou em rede com limite de uso.
  static Future<bool> isMetered() async =>
      Platform.isAndroid && (await _ch.invokeMethod<bool>('metered') ?? false);

  static bool get canMirror => Platform.isAndroid || Platform.isWindows;

  /// Abre a tela de espelhamento do próprio sistema.
  static Future<bool> openMirroring() async {
    try {
      if (Platform.isAndroid) return await _ch.invokeMethod<bool>('mirror') ?? false;
      return await launchUrl(Uri.parse('ms-settings-connectabledevices:devicediscovery'));
    } on PlatformException {
      return false;
    }
  }
}
