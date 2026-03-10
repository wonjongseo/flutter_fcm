import 'dart:io';

import 'package:fcm_test/feature/push/repository/voip_native_bridge_repository.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';

/// 플랫폼별 시스템 통화 UI 연동 브리지.
///
/// 컨트롤러 레이어는 플랫폼 분기 없이 이 인터페이스만 호출한다.
abstract class CallPlatformUiRepository {
  /// Flutter 통화 세션이 시작될 때 호출된다.
  /// 구현체는 네이티브 시스템 통화 UI를 열거나 동기화할 수 있다.
  Future<void> onSessionStarted({
    required String callId,
    required bool isCaller,
  });

  /// WebRTC가 connected 상태를 보고할 때 호출된다.
  Future<void> onConnected(String callId);

  /// 통화 종료 시 호출되며, 네이티브/시스템 통화 UI를 닫는 데 사용한다.
  Future<void> endSystemCallUi({
    required String callId,
    String? callUuid,
  });
}

/// `flutter_callkit_incoming` 기반 Android 구현체.
class _AndroidCallPlatformUiRepository implements CallPlatformUiRepository {
  /// 컨트롤러 생명주기 내 중복 `startCall` 호출 방지 플래그.
  bool _outgoingUiStarted = false;

  @override
  Future<void> onSessionStarted({
    required String callId,
    required bool isCaller,
  }) async {
    if (!isCaller || _outgoingUiStarted) return;

    // Android 진행 중 통화 UI(칩/알림)를 표시한다.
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
    // Android 통화 UI를 connected 상태로 전환한다.
    try {
      await FlutterCallkitIncoming.setCallConnected(callId);
    } catch (_) {}
  }

  @override
  Future<void> endSystemCallUi({
    required String callId,
    String? callUuid,
  }) async {
    // callId 기준으로 Android 시스템 통화 UI를 종료한다.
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
    // iOS 수신/발신 시스템 UI는 네이티브(CallKit/PushKit)에서 처리한다.
  }

  @override
  Future<void> onConnected(String callId) async {
    // 이 앱에서는 iOS 연결 상태 갱신 동작이 필요 없다.
  }

  @override
  Future<void> endSystemCallUi({
    required String callId,
    String? callUuid,
  }) async {
    // iOS CallKit 종료에는 UUID가 필요하다.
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

/// 컨트롤러 레이어에서 플랫폼 분기를 숨기는 팩토리 함수.
CallPlatformUiRepository createCallPlatformUiRepository() {
  if (Platform.isAndroid) return _AndroidCallPlatformUiRepository();
  if (Platform.isIOS) return _IosCallPlatformUiRepository();
  return _NoopCallPlatformUiRepository();
}
