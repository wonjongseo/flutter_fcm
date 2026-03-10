import 'dart:io';

import 'package:fcm_test/feature/call/controller/call_session_controller.dart';
import 'package:fcm_test/feature/call/view/call_screen.dart';
import 'package:fcm_test/feature/detail/screen/detail_screen.dart';
import 'package:fcm_test/feature/push/repository/push_token_repository.dart';
import 'package:fcm_test/feature/push/repository/voip_native_bridge_repository.dart';
import 'package:fcm_test/feature/call/repository/webrtc_signaling_repository.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:get/get.dart';

/// 푸시 알림 처리 흐름을 총괄하는 컨트롤러.
///
/// 역할:
/// 1. FCM + 로컬 알림 초기화
/// 2. FCM/VoIP 토큰 서버 등록
/// 3. 수신 통화 이벤트를 통화 화면으로 라우팅
class PushController {
  PushController({required PushTokenRepository repository})
    : _repository = repository;

  final PushTokenRepository _repository;
  /// 토큰/포그라운드 메시지 스트림의 FCM 진입점.
  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  /// 포그라운드/폴백 알림 표시에 사용하는 로컬 알림 플러그인.
  final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();

  /// 이벤트 리스너 중복 등록 방지 플래그.
  bool _voipListenerAttached = false;
  bool _callkitListenerAttached = false;

  /// 라우트 중복 진입 방지를 위한 최소 통화 상태 메모리.
  String? _activeCallId;
  bool _inCall = false;
  /// 앱 callId와 iOS 네이티브 CallKit UUID 매핑.
  final Map<String, String> _callUuidByCallId = <String, String>{};

  static const AndroidNotificationChannel _androidChannel =
      AndroidNotificationChannel(
        'high_importance_channel',
        'android_channel_name',
        description: 'android_channel_description',
        importance: Importance.max,
      );

  /// 푸시/이벤트 파이프라인을 초기화한다.
  Future<void> init() async {
    await _initLocalNotifications();
    await _requestPushPermission();

    await _messaging.setForegroundNotificationPresentationOptions(
      alert: true,
      sound: true,
      badge: true,
    );

    await _registerCurrentFcmToken();
    await _initVoipListenerIfNeeded();
    await _initAndroidCallkitListenerIfNeeded();

    _messaging.onTokenRefresh.listen(_repository.registerFcmToken);

    FirebaseMessaging.onMessage.listen((msg) async {
      final type = msg.data['type']?.toString();
      if (type == 'incoming_call' && Platform.isAndroid) {
        // Android 포그라운드에서는 직접 네이티브 통화 UI를 띄운다.
        await _showAndroidIncomingCall(msg.data);
        return;
      }

      // iOS 포그라운드 표시는 위의 시스템 옵션으로 처리된다.
      if (Platform.isIOS) return;

      await _showForegroundNotification(msg);
    });
  }

  /// 로컬 알림/FCM 탭으로 앱이 열린 경우를 처리하는 핸들러 초기화.
  Future<void> initTapHandler() async {
    // 로컬 알림 클릭으로 앱 실행된 경우 처리.
    final launchDetails = await _local.getNotificationAppLaunchDetails();
    final launchedByLocalNotification =
        launchDetails?.didNotificationLaunchApp ?? false;
    final localPayload = launchDetails?.notificationResponse?.payload;

    if (launchedByLocalNotification &&
        localPayload != null &&
        localPayload.isNotEmpty) {
      _handlePushRoute(_decodePayload(localPayload));
    }

    // FCM 알림 클릭으로 앱 실행된 경우 처리.
    final initialMsg = await FirebaseMessaging.instance.getInitialMessage();
    if (initialMsg != null) {
      _handlePushRoute(initialMsg.data);
    }

    // 앱 프로세스가 살아있는 상태의 알림 클릭 처리.
    FirebaseMessaging.onMessageOpenedApp.listen((msg) {
      _handlePushRoute(msg.data);
    });
  }

  Future<void> _initVoipListenerIfNeeded() async {
    if (!Platform.isIOS || _voipListenerAttached) return;
    _voipListenerAttached = true;

    VoipNativeBridge.startListening(
      onVoipToken: _repository.registerVoipToken,
      // 네이티브 incoming 이벤트는 현재 진단 목적만 사용.
      onIncoming: (_) {},
      onAccept: (data) async {
        final callId = (data['callId'] ?? '').toString();
        final callUuid = (data['uuid'] ?? '').toString();
        _openCallScreenIfNeeded(callId, callUuid: callUuid);
      },
      onEnd: (data) async {
        final callId = (data['callId'] ?? '').toString();
        if (callId.isEmpty) return;

        await WebRtcSignaling.markEndedByCallId(callId, endedBy: 'ios_native');

        // 네이티브 종료 이벤트 이후 Flutter 라우트 상태 정리.
        _clearCallStateIfActive(callId);
      },
    );
  }

  Future<void> _initAndroidCallkitListenerIfNeeded() async {
    if (!Platform.isAndroid || _callkitListenerAttached) return;
    _callkitListenerAttached = true;

    FlutterCallkitIncoming.onEvent.listen((event) {
      if (event == null) return;

      final body =
          event.body is Map
              ? Map<String, dynamic>.from(event.body as Map)
              : <String, dynamic>{};
      final extraRaw = body['extra'];
      final extra =
          extraRaw is Map
              ? Map<String, dynamic>.from(extraRaw)
              : <String, dynamic>{};

      final callId = (extra['callId'] ?? body['id'] ?? '').toString();
      if (callId.isEmpty) return;

      if (event.event == Event.actionCallAccept) {
        // 사용자가 Android 네이티브 통화 UI에서 수락함.
        _openCallScreenIfNeeded(callId);
        return;
      }

      if (event.event == Event.actionCallDecline ||
          event.event == Event.actionCallEnded ||
          event.event == Event.actionCallTimeout) {
        WebRtcSignaling.markEndedByCallId(
          callId,
          endedBy: 'android_callkit',
        ).catchError((_) {});

        _endAndroidCallkitUi(callId);
        _clearCallStateIfActive(callId);
      }
    });
  }

  Future<void> _registerCurrentFcmToken() async {
    final token = await _messaging.getToken();
    if (token != null && token.isNotEmpty) {
      await _repository.registerFcmToken(token);
    }
  }

  Future<void> _requestPushPermission() async {
    // 시스템 푸시 권한 요청.
    await _messaging.requestPermission(alert: true, badge: true, sound: true);

    final androidPlugin =
        _local
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();

    // Android 13+ 런타임 알림 권한 요청.
    await androidPlugin?.requestNotificationsPermission();
  }

  Future<void> _initLocalNotifications() async {
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosInit = DarwinInitializationSettings();

    const initSettings = InitializationSettings(
      android: androidInit,
      iOS: iosInit,
    );

    await _local.initialize(
      initSettings,
      onDidReceiveNotificationResponse: (resp) {
        // 로컬 알림 탭 시 앱 라우팅 처리.
        final payload = resp.payload;
        if (payload == null || payload.isEmpty) return;
        _handlePushRoute(_decodePayload(payload));
      },
    );

    final androidPlugin =
        _local
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();

    await androidPlugin?.createNotificationChannel(_androidChannel);
  }

  Future<void> _showForegroundNotification(RemoteMessage msg) async {
    final title = msg.notification?.title ?? 'Notification';
    final body = msg.notification?.body ?? 'Body';

    final data = msg.data;
    final route = data['route']?.toString() ?? '';
    final id = data['id']?.toString() ?? '';
    final payload =
        'route=${Uri.encodeComponent(route)}&id=${Uri.encodeComponent(id)}';

    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'high_importance_channel',
        'android_channel_name',
        channelDescription: 'Desc',
        importance: Importance.max,
        priority: Priority.high,
      ),

      iOS: DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      ),
    );

    final notificationId = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _local.show(notificationId, title, body, details, payload: payload);
  }

  /// Android 수신 통화 시스템 UI를 표시한다.
  Future<void> _showAndroidIncomingCall(Map<String, dynamic> data) async {
    final callId = data['callId']?.toString() ?? '';
    final callerName = data['callerName']?.toString() ?? 'Unknown';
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
      ios: const IOSParams(
        supportsVideo: false,
        handleType: 'generic',
        supportsDTMF: true,
        supportsHolding: false,
        supportsGrouping: false,
        supportsUngrouping: false,
      ),
    );

    try {
      await FlutterCallkitIncoming.showCallkitIncoming(params);
    } catch (_) {
      // 플러그인 호출 실패 시 전체화면 로컬 알림으로 폴백.
      await _showIncomingCallFallbackNotification(data);
    }
  }

  /// 수신 통화 알림 폴백 경로.
  Future<void> _showIncomingCallFallbackNotification(
    Map<String, dynamic> data,
  ) async {
    final callerName = data['callerName']?.toString() ?? 'Unknown';
    final callId = data['callId']?.toString() ?? '';
    final route = data['route']?.toString() ?? '/call';
    final payload =
        'route=${Uri.encodeComponent(route)}&callId=${Uri.encodeComponent(callId)}';

    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'high_importance_channel',
        'android_channel_name',
        channelDescription: 'Incoming call notifications',
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.call,
        visibility: NotificationVisibility.public,
        fullScreenIntent: true,
        ongoing: true,
        autoCancel: false,
        timeoutAfter: 30000,
        ticker: 'Incoming call',
        playSound: true,
      ),
    );

    final notificationId = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _local.show(
      notificationId,
      'Incoming call',
      '$callerName is calling',
      details,
      payload: payload,
    );
  }

  void _handlePushRoute(Map<String, dynamic> data) {
    // 일반 푸시 딥링크 라우팅 처리.
    final route = data['route']?.toString();
    if (route == null || route.isEmpty) return;

    if (route == '/call') {
      final callId = data['callId']?.toString() ?? data['id']?.toString() ?? '';
      _openCallScreenIfNeeded(callId);
      return;
    }

    if (route == DetailScreen.name) {
      final id = data['id']?.toString();
      Get.toNamed(DetailScreen.name, arguments: <String, dynamic>{'id': id});
      return;
    }

    Get.toNamed(route, arguments: data);
  }

  void _openCallScreenIfNeeded(String callId, {String? callUuid}) {
    if (callId.isEmpty) return;
    // 같은 활성 통화에 대한 중복 화면 열기 요청은 무시한다.
    if (_inCall && _activeCallId == callId) return;

    if (callUuid != null && callUuid.isNotEmpty) {
      _callUuidByCallId[callId] = callUuid;
    }

    _inCall = true;
    _activeCallId = callId;
    final resolvedCallUuid = _callUuidByCallId[callId];
    final tag = CallScreen.buildControllerTag(callId);

    Get.to(
      () => CallScreen(
        callId: callId,
        isCaller: false,
        callUuid: resolvedCallUuid,
        controllerTag: tag,
      ),
      binding: BindingsBuilder(() {
        if (!Get.isRegistered<CallSessionController>(tag: tag)) {
          Get.put(
            CallSessionController(
              callId: callId,
              isCaller: false,
              callUuid: resolvedCallUuid,
            ),
            tag: tag,
          );
        }
      }),
    );
  }

  void _clearCallStateIfActive(String callId) {
    if (_activeCallId != callId) return;

    _inCall = false;
    _activeCallId = null;
    _callUuidByCallId.remove(callId);

    // 통화 화면이 남아 있으면 상단 라우트를 닫는다.
    if (Get.currentRoute != '/') {
      Get.back();
    }
  }

  Future<void> _endAndroidCallkitUi(String callId) async {
    if (!Platform.isAndroid || callId.isEmpty) return;

    try {
      await FlutterCallkitIncoming.endCall(callId);
    } catch (_) {}
  }

  Map<String, dynamic> _decodePayload(String payload) {
    // 로컬 알림에서 사용하는 `key=value&...` 형태 payload 파싱.
    final map = <String, dynamic>{};
    for (final part in payload.split('&')) {
      final kv = part.split('=');
      if (kv.length == 2) {
        map[Uri.decodeComponent(kv[0])] = Uri.decodeComponent(kv[1]);
      }
    }
    return map;
  }
}
