import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fcm_test/feature/call/screen/call_screen.dart';
import 'package:fcm_test/feature/detail/screen/detail_screen.dart';
import 'package:fcm_test/feature/service/voip_native_bridge.dart';
import 'package:fcm_test/feature/service/webrtc_signaling_service.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:get/get.dart';

class PushService {
  PushService(this.serverBaseUrl);
  final String serverBaseUrl;

  final _dio = Dio();
  final _messaging = FirebaseMessaging.instance;

  final _local = FlutterLocalNotificationsPlugin();

  // ✅ iOS VoIP 토큰 등록을 "중복으로" 여러번 하지 않기 위한 플래그
  bool _voipListenerAttached = false;
  bool _callkitListenerAttached = false;
  StreamSubscription<CallEvent?>? _callkitSub;

  String get _testDeviceId => Platform.isIOS ? "test-ios" : "test-aos";

  static const _androidChannel = AndroidNotificationChannel(
    "high_importance_channel",
    "android_channel_name",
    description: "android_channel_description",
    importance: Importance.max,
  );

  Future<void> init() async {
    await _initLocalNotification();
    await _requestPermission();

    await _messaging.setForegroundNotificationPresentationOptions(
      alert: true,
      sound: true,
      badge: true,
    );

    // ✅ FCM 토큰 등록(기존)
    await _registerCurrentToken();

    // ✅ iOS면 VoIP token 리스너 붙이고, token 오면 서버에 /register-voip로 저장
    await _initVoipTokenRegisterIfNeeded();
    await _initAndroidCallkitIfNeeded();

    _messaging.onTokenRefresh.listen((token) async {
      await _registerTokenToServer(token);
    });

    // 포그라운드 수신 - 로컬 노티로 직접표시
    FirebaseMessaging.onMessage.listen((msg) async {
      final type = msg.data['type']?.toString();
      if (type == 'incoming_call') {
        if (Platform.isAndroid) {
          await _showAndroidCallkitIncoming(msg.data);
          return;
        }
      }

      // iOS는 setForegroundNotificationPresentationOptions로 시스템 알림이 이미 표시됨.
      if (Platform.isIOS) return;
      await _showForegroundNotification(msg);
    });
  }

  String? _activeCallId;
  bool _inCall = false;
  final Map<String, String> _callUuidByCallId = <String, String>{};

  void _openCallScreenIfNeeded(String callId, {String? callUuid}) {
    if (callId.isEmpty) return;
    if (_inCall && _activeCallId == callId) return;
    if (callUuid != null && callUuid.isNotEmpty) {
      _callUuidByCallId[callId] = callUuid;
    }
    _inCall = true;
    _activeCallId = callId;
    Get.to(
      () => CallScreen(
        callId: callId,
        isCaller: false,
        callUuid: _callUuidByCallId[callId],
      ),
    );
  }

  Future<void> _startAndroidOngoingCallUi(
    String callId,
    String callerName,
  ) async {
    if (!Platform.isAndroid || callId.isEmpty) return;
    final params = CallKitParams(
      id: callId,
      nameCaller: callerName,
      appName: 'FCM Test',
      handle: 'Connected call',
      type: 1,
      extra: <String, dynamic>{
        'callId': callId,
        'route': '/call',
        'callerName': callerName,
      },
      callingNotification: const NotificationParams(
        showNotification: true,
        isShowCallback: true,
        subtitle: 'In call',
        callbackText: 'Return',
      ),
      android: const AndroidParams(
        isCustomNotification: true,
        isShowCallID: true,
        incomingCallNotificationChannelName: 'Incoming Call',
        missedCallNotificationChannelName: 'Missed Call',
      ),
      ios: const IOSParams(handleType: 'generic'),
    );
    try {
      await FlutterCallkitIncoming.startCall(params);
    } catch (_) {}
  }

  Future<void> _endAndroidCallkitUi(String callId) async {
    if (!Platform.isAndroid || callId.isEmpty) return;
    try {
      await FlutterCallkitIncoming.endCall(callId);
    } catch (_) {}
  }

  // =========================
  // ✅ 추가: iOS VoIP 토큰 등록
  // =========================
  Future<void> _initVoipTokenRegisterIfNeeded() async {
    print("_initVoipTokenRegisterIfNeeded");
    if (!Platform.isIOS) return; // iOS에서만 필요
    if (_voipListenerAttached) return; // 중복 방지
    _voipListenerAttached = true;

    // VoipNativeBridge는 iOS 네이티브(AppDelegate)에서 보내는 이벤트를 수신함
    VoipNativeBridge.startListening(
      onVoipToken: (voipToken) async {
        if (voipToken.isEmpty) return;
        await _registerVoipTokenToServer(voipToken);
      },

      onIncoming: (data) {
        print("incoming : $data");
      },
      onAccept: (data) async {
        print('onAccept');
        print('data : ${data}');

        final callId = (data['callId'] ?? '').toString();
        final callUuid = (data['uuid'] ?? '').toString();
        _openCallScreenIfNeeded(callId, callUuid: callUuid);
      },
      onEnd: (data) async {
        final callId = (data['callId'] ?? '').toString();
        if (callId.isEmpty) return;

        // 네이티브(CallKit)에서 종료한 경우도 상대에게 종료를 전파해야 한다.
        try {
          await WebRtcSignaling.markEndedByCallId(
            callId,
            endedBy: 'ios_native',
          );
        } catch (_) {}

        if (_activeCallId == callId) {
          _inCall = false;
          _activeCallId = null;
          _callUuidByCallId.remove(callId);
          if (Get.currentRoute != '/') {
            Get.back();
          }
        }
      },
    );
  }

  Future<void> _initAndroidCallkitIfNeeded() async {
    if (!Platform.isAndroid) return;
    if (_callkitListenerAttached) return;
    _callkitListenerAttached = true;

    _callkitSub = FlutterCallkitIncoming.onEvent.listen((event) {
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
      final callerName =
          (extra['callerName'] ?? body['nameCaller'] ?? 'Unknown').toString();

      if (callId.isEmpty) return;

      if (event.event == Event.actionCallAccept) {
        _openCallScreenIfNeeded(callId);
        _startAndroidOngoingCallUi(callId, callerName);
        return;
      }

      if (event.event == Event.actionCallDecline ||
          event.event == Event.actionCallEnded ||
          event.event == Event.actionCallTimeout) {
        // Android 시스템 UI에서 끊은 경우도 상대에게 종료를 전파한다.
        WebRtcSignaling.markEndedByCallId(
          callId,
          endedBy: 'android_callkit',
        ).catchError((_) {});

        _endAndroidCallkitUi(callId);
        if (_activeCallId == callId) {
          _inCall = false;
          _activeCallId = null;
          _callUuidByCallId.remove(callId);
          if (Get.currentRoute != '/') {
            Get.back();
          }
        }
      }
    });
  }

  // ✅ 추가: iOS VoIP 토큰을 서버에 저장
  Future<void> _registerVoipTokenToServer(String voipToken) async {
    await _dio.post(
      '$serverBaseUrl/register-voip',
      data: {
        'token': voipToken,
        'platform': 'ios',
        'deviceId': _testDeviceId, // test-ios
      },
      options: Options(headers: {"Content-Type": "application/json"}),
    );

    print("✅ registered VoIP token deviceId=$_testDeviceId");
  }

  Future<void> _initLocalNotification() async {
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosInit = DarwinInitializationSettings();

    const initSettings = InitializationSettings(
      android: androidInit,
      iOS: iosInit,
    );

    await _local.initialize(
      initSettings,
      onDidReceiveNotificationResponse: (NotificationResponse resp) {
        final payload = resp.payload;
        if (payload == null || payload.isEmpty) return;

        final data = _decodePayload(payload);
        handlePushRoute(data);
      },
    );

    // Android 채널 생성
    final androidPlugin =
        _local
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
    await androidPlugin?.createNotificationChannel(_androidChannel);
  }

  Future<void> _requestPermission() async {
    await _messaging.requestPermission(alert: true, badge: true, sound: true);

    final androidPlugin =
        _local
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();

    await androidPlugin?.requestNotificationsPermission();
  }

  Future<void> _registerCurrentToken() async {
    final token = await _messaging.getToken();
    if (token != null && token.isNotEmpty) {
      await _registerTokenToServer(token);
    }
  }

  Future<void> _registerTokenToServer(String token) async {
    final platform = Platform.isIOS ? "ios" : "android";

    await _dio.post(
      '$serverBaseUrl/register',
      data: {
        'token': token,
        'platform': platform,
        'deviceId': _testDeviceId, // test-ios / test-aos
      },
      options: Options(headers: {"Content-Type": "application/json"}),
    );

    print("✅ registered FCM token platform=$platform deviceId=$_testDeviceId");
  }

  Future<void> _showForegroundNotification(RemoteMessage msg) async {
    final title = msg.notification?.title ?? 'Notification';
    final body = msg.notification?.body ?? 'Body';

    final data = msg.data;
    final route = data['route']?.toString() ?? '';
    final id = data['id']?.toString() ?? '';
    final payload =
        'route=${Uri.encodeComponent(route)}&id=${Uri.encodeComponent(id)}';

    const androidDetails = AndroidNotificationDetails(
      'high_importance_channel',
      'android_channel_name',
      channelDescription: 'Desc',
      importance: Importance.max,
      priority: Priority.high,
    );

    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    );

    const details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );
    final notificationId = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _local.show(notificationId, title, body, details, payload: payload);
  }

  Future<void> _showIncomingCallNotification(RemoteMessage msg) async {
    await _showIncomingCallNotificationFromData(msg.data);
  }

  Future<void> _showIncomingCallNotificationFromData(
    Map<String, dynamic> data,
  ) async {
    final callerName = data['callerName']?.toString() ?? 'Unknown';
    final callId = data['callId']?.toString() ?? '';
    final route = data['route']?.toString() ?? '/call';
    final payload =
        'route=${Uri.encodeComponent(route)}&callId=${Uri.encodeComponent(callId)}';

    const androidDetails = AndroidNotificationDetails(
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
    );

    const details = NotificationDetails(android: androidDetails);
    final notificationId = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _local.show(
      notificationId,
      'Incoming call',
      '$callerName is calling',
      details,
      payload: payload,
    );
  }

  Future<void> _showAndroidCallkitIncoming(Map<String, dynamic> data) async {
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
      // fallback: 플러그인 실패 시 기존 알림 경로 사용
      await _showIncomingCallNotificationFromData(data);
    }
  }

  Map<String, dynamic> _decodePayload(String payload) {
    final map = <String, dynamic>{};
    for (final part in payload.split('&')) {
      final kv = part.split('=');
      if (kv.length == 2) {
        map[Uri.decodeComponent(kv[0])] = Uri.decodeComponent(kv[1]);
      }
    }
    return map;
  }

  void handlePushRoute(Map<String, dynamic> data) {
    final route = data['route']?.toString();
    if (route == null || route.isEmpty) {
      print('route is empty');
      return;
    }

    if (route == '/call') {
      final callId = data['callId']?.toString() ?? data['id']?.toString() ?? '';
      if (callId.isEmpty) {
        print('callId is empty');
        return;
      }
      if (_inCall && _activeCallId == callId) return;

      _inCall = true;
      _activeCallId = callId;
      Get.to(() => CallScreen(callId: callId, isCaller: false));
      return;
    }

    if (route == DetailScreen.name) {
      final id = data['id']?.toString();
      Get.toNamed(DetailScreen.name, arguments: {'id': id});
      return;
    }

    Get.toNamed(route, arguments: data);
  }

  Future<void> initTapHandler() async {
    final launchDetails = await _local.getNotificationAppLaunchDetails();
    final launchedByLocalNotification =
        launchDetails?.didNotificationLaunchApp ?? false;
    final localPayload = launchDetails?.notificationResponse?.payload;
    if (launchedByLocalNotification &&
        localPayload != null &&
        localPayload.isNotEmpty) {
      handlePushRoute(_decodePayload(localPayload));
    }

    final initialMsg = await FirebaseMessaging.instance.getInitialMessage();
    if (initialMsg != null) {
      handlePushRoute(initialMsg.data);
    }

    FirebaseMessaging.onMessageOpenedApp.listen((msg) {
      handlePushRoute(msg.data);
    });
  }
}
