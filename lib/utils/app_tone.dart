import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class AppTone {
  AppTone._();

  static const String _assetPath = 'assets/ring/paytune.mp3';

  static final AudioPlayer _player = AudioPlayer();

  static bool _enabled = true;

  static set enabled(bool value) => _enabled = value;

  static Future<Uint8List?> _loadAssetBytes() async {
    try {
      final data = await rootBundle.load(_assetPath);
      return data.buffer.asUint8List();
    } catch (error, stack) {
      debugPrint('[AppTone] failed to load asset bytes: $error');
      debugPrintStack(label: '[AppTone] bytes load stack', stackTrace: stack);
      return null;
    }
  }

  static Future<void> _configureAndroid() async {
    try {
      await _player.setAudioContext(
        AudioContext(
          android: AudioContextAndroid(
            isSpeakerphoneOn: false,
            stayAwake: false,
            usageType: AndroidUsageType.notification,
            audioFocus: AndroidAudioFocus.gainTransientMayDuck,
          ),
          iOS: AudioContextIOS(
            category: AVAudioSessionCategory.playback,
            options: const <AVAudioSessionOptions>{},
          ),
        ),
      );
    } catch (_) {}
  }

  static Future<void> playSuccessTone() async {
    if (!_enabled) return;
    try {
      HapticFeedback.mediumImpact();
    } catch (_) {}
    try {
      await Future<void>.delayed(Duration.zero);
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          await _configureAndroid();
          await _player.stop();
          await _player.setReleaseMode(ReleaseMode.stop);
          final bytes = await _loadAssetBytes();
          if (bytes != null && bytes.isNotEmpty) {
            await _player.play(
              BytesSource(bytes),
              volume: 1.0,
              mode: PlayerMode.mediaPlayer,
            );
            debugPrint(
              '[AppTone] played via BytesSource (length=${bytes.length})',
            );
          } else {
            debugPrint(
              '[AppTone] asset bytes empty or unavailable; fallback AssetSource',
            );
            await _player.play(
              AssetSource(_assetPath),
              volume: 1.0,
              mode: PlayerMode.mediaPlayer,
            );
          }
        } catch (error, stack) {
          debugPrint('[AppTone] playSuccessTone inner failed: $error');
          debugPrintStack(label: '[AppTone] inner stack', stackTrace: stack);
          try {
            HapticFeedback.heavyImpact();
          } catch (_) {}
          try {
            SystemSound.play(SystemSoundType.click);
          } catch (_) {}
        }
      });
    } catch (error, stack) {
      debugPrint('[AppTone] playSuccessTone failed: $error');
      debugPrintStack(label: '[AppTone] stack', stackTrace: stack);
    }
  }

  static Future<void> stop() async {
    try {
      await _player.stop();
    } catch (_) {}
  }

  static Future<void> dispose() async {
    try {
      await _player.dispose();
    } catch (_) {}
  }
}
