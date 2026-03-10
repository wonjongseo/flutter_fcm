import 'dart:io';

import 'package:fcm_test/firebase_options.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';

/// 앱 프로세스가 포그라운드가 아닐 때 동작하는 FCM 백그라운드 핸들러.
///
/// 이 프로젝트에서는 Android에서만 사용한다.
/// iOS 수신 통화 경로는 PushKit 네이티브 코드에서 처리한다.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (!Platform.isAndroid) return;

  // 백그라운드 isolate에서는 Firebase를 별도로 초기화해야 한다.
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // incoming_call 타입 데이터 payload만 처리한다.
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
    // 앱이 백그라운드/종료 상태여도 Android 수신 통화 UI를 띄운다.
    await FlutterCallkitIncoming.showCallkitIncoming(params);
  } catch (_) {
    // 백그라운드 표시 실패는 무시한다.
  }
}
