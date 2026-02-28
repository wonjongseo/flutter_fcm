import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fcm_test/feature/detail/screen/detail_screen.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:get/get.dart';

class PushService {
  PushService(this.serverBaseUrl);
  final String serverBaseUrl;

  final _dio = Dio();
  final _messaging = FirebaseMessaging.instance;

  final _local = FlutterLocalNotificationsPlugin();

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

    await _registerCurrentToken();

    _messaging.onTokenRefresh.listen((token) async {
      await _registerTokenToServer(token);
    });

    // 포그라운드 수신 - 로컬 노티로 직접표시
    FirebaseMessaging.onMessage.listen((msg) async {
      // iOS는 setForegroundNotificationPresentationOptions로 시스템 알림이 이미 표시됨.
      if (Platform.isIOS) return;
      await _showForegroundNotification(msg);
    });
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
        // 우리가 show() 할 때 payload로 넣었던 값
        final payload = resp.payload;
        if (payload == null || payload.isEmpty) return;

        // payload를 "간단한 querystring" 형태로 넣었다면 파싱해서 data로 변환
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
    // ios permission
    await _messaging.requestPermission(alert: true, badge: true, sound: true);

    // aos 13+ permission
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
      data: {'token': token, 'platform': platform, 'deviceId': 'test-device'},
      options: Options(headers: {"Content-Type": "application/json"}),
    );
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

  // payload 예: "route=/detail&id=123"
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

    if (route == DetailScreen.name) {
      final id = data['id']?.toString();
      Get.toNamed(DetailScreen.name, arguments: {'id': id});
      return;
    }

    Get.toNamed(route, arguments: data);
  }

  Future<void> initTapHandler() async {
    // 1.앱이 종료 상태에서 알림 탭
    final initialMsg = await FirebaseMessaging.instance.getInitialMessage();
    if (initialMsg != null) {
      handlePushRoute(initialMsg.data);
    }

    //앱이 백그라운드에 있다가 알림 탭으로 열린경우

    FirebaseMessaging.onMessageOpenedApp.listen((msg) {
      handlePushRoute(msg.data);
    });
  }
}
