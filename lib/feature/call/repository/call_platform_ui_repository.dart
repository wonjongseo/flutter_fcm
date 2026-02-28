import 'dart:io';

import 'package:fcm_test/feature/push/repository/voip_native_bridge_repository.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';

/// Platform-specific bridge for call system UI integration.
///
/// Controller layer should call this interface without platform branching.
abstract class CallPlatformUiRepository {
  Future<void> onSessionStarted({
    required String callId,
    required bool isCaller,
  });

  Future<void> onConnected(String callId);

  Future<void> endSystemCallUi({
    required String callId,
    String? callUuid,
  });
}

class _AndroidCallPlatformUiRepository implements CallPlatformUiRepository {
  bool _outgoingUiStarted = false;

  @override
  Future<void> onSessionStarted({
    required String callId,
    required bool isCaller,
  }) async {
    if (!isCaller || _outgoingUiStarted) return;

    final params = CallKitParams(
      id: callId,
      nameCaller: 'Outgoing call',
      appName: 'FCM Test',
      handle: 'Calling...',
      type: 0,
      extra: <String, dynamic>{'callId': callId, 'route': '/call'},
      callingNotification: const NotificationParams(
        showNotification: true,
        isShowCallback: true,
        subtitle: 'In call',
        callbackText: 'Return',
      ),
      android: const AndroidParams(
        isCustomNotification: true,
        incomingCallNotificationChannelName: 'Incoming Call',
        missedCallNotificationChannelName: 'Missed Call',
      ),
    );

    try {
      await FlutterCallkitIncoming.startCall(params);
      _outgoingUiStarted = true;
    } catch (_) {}
  }

  @override
  Future<void> onConnected(String callId) async {
    try {
      await FlutterCallkitIncoming.setCallConnected(callId);
    } catch (_) {}
  }

  @override
  Future<void> endSystemCallUi({
    required String callId,
    String? callUuid,
  }) async {
    try {
      await FlutterCallkitIncoming.endCall(callId);
    } catch (_) {}
  }
}

class _IosCallPlatformUiRepository implements CallPlatformUiRepository {
  @override
  Future<void> onSessionStarted({
    required String callId,
    required bool isCaller,
  }) async {
    // iOS incoming/outgoing system UI is handled natively (CallKit/PushKit).
  }

  @override
  Future<void> onConnected(String callId) async {
    // No-op for iOS in this app.
  }

  @override
  Future<void> endSystemCallUi({
    required String callId,
    String? callUuid,
  }) async {
    final uuid = callUuid;
    if (uuid == null || uuid.isEmpty) return;
    try {
      await VoipNativeBridge.endCallByUuid(uuid);
    } catch (_) {}
  }
}

class _NoopCallPlatformUiRepository implements CallPlatformUiRepository {
  @override
  Future<void> onSessionStarted({
    required String callId,
    required bool isCaller,
  }) async {}

  @override
  Future<void> onConnected(String callId) async {}

  @override
  Future<void> endSystemCallUi({
    required String callId,
    String? callUuid,
  }) async {}
}

CallPlatformUiRepository createCallPlatformUiRepository() {
  if (Platform.isAndroid) return _AndroidCallPlatformUiRepository();
  if (Platform.isIOS) return _IosCallPlatformUiRepository();
  return _NoopCallPlatformUiRepository();
}

