import 'dart:io';

import 'package:dio/dio.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class PushService {
  PushService(this.serverBaseUrl);
  final String serverBaseUrl;

  final _dio = Dio();
  final _messaging = FirebaseMessaging.instance;

  final _local = FlutterLocalNotificationsPlugin();

  static const _androidChannel = AndroidNotificationChannel(
    "high_importance_channel",
    "android_chanel_name",
    description: "android_chanel_description",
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
      print('token : ${token}');

      await _registerTokenToServer(token);
    });

    // 포그라운드 수신 - 로컬 노티로 직접표시
    FirebaseMessaging.onMessage.listen((msg) async {
      await _showForgroundNotification(msg);
    });

    FirebaseMessaging.onMessageOpenedApp.listen((msg) {
      print("TAPED MESSAGE : ${msg.data}");
    });
  }

  Future<void> _initLocalNotification() async {
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosInit = DarwinInitializationSettings();

    const initSettings = InitializationSettings(
      android: androidInit,
      iOS: iosInit,
    );

    await _local.initialize(initSettings);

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
    // A
  }

  Future<void> _registerTokenToServer(String token) async {
    final platform = Platform.isIOS ? "ios" : "android";

    await _dio.post(
      '$serverBaseUrl/register',
      data: {'token': token, 'platform': platform, 'deviceId': 'test-device'},
      options: Options(headers: {"Content-Type": "application/json"}),
    );
  }

  Future<void> _showForgroundNotification(RemoteMessage msg) async {
    final title = msg.notification?.title ?? 'Notification';
    final body = msg.notification?.body ?? 'Body';

    const androidDetails = AndroidNotificationDetails(
      'high_importance_channel',
      'android_chanel_name',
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
    final id = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _local.show(id, title, body, details, payload: msg.data.toString());
  }
}
