import 'dart:io';

import 'package:fcm_test/firebase_options.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';

/// Background FCM handler used when app process is not in foreground.
///
/// Android-only in this project:
/// iOS incoming call path is handled by PushKit native code.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (!Platform.isAndroid) return;

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  if (message.data['type']?.toString() != 'incoming_call') return;

  final callId = message.data['callId']?.toString() ?? '';
  final callerName = message.data['callerName']?.toString() ?? 'Unknown';
  if (callId.isEmpty) return;

  final params = CallKitParams(
    id: callId,
    nameCaller: callerName,
    appName: 'FCM Test',
    handle: 'Incoming call',
    type: 0,
    duration: 30000,
    textAccept: 'Accept',
    textDecline: 'Decline',
    extra: <String, dynamic>{'callId': callId, 'route': '/call'},
    android: const AndroidParams(
      isCustomNotification: true,
      isShowLogo: false,
      ringtonePath: 'system_ringtone_default',
      backgroundColor: '#0955fa',
      actionColor: '#4CAF50',
      textColor: '#ffffff',
      incomingCallNotificationChannelName: 'Incoming Call',
      missedCallNotificationChannelName: 'Missed Call',
      isShowFullLockedScreen: true,
    ),
  );

  try {
    await FlutterCallkitIncoming.showCallkitIncoming(params);
  } catch (_) {
    // Ignore background fallback errors.
  }
}
