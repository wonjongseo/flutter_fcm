import 'dart:io';

import 'package:fcm_test/feature/call/screen/device_picker_screen.dart';
import 'package:fcm_test/feature/detail/screen/detail_screen.dart';
import 'package:fcm_test/feature/main/screen/main_screen.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'firebase_options.dart';
import 'push_service.dart';

String baseUrl = 'http://192.168.128.161:3000';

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
    return;
  } catch (_) {}

  // const channel = AndroidNotificationChannel(
  //   'high_importance_channel',
  //   'android_channel_name',
  //   description: 'Incoming call notifications',
  //   importance: Importance.max,
  // );
  // const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
  // const iosInit = DarwinInitializationSettings();
  // const initSettings = InitializationSettings(
  //   android: androidInit,
  //   iOS: iosInit,
  // );

  // final local = FlutterLocalNotificationsPlugin();
  // await local.initialize(initSettings);
  // final androidPlugin =
  //     local
  //         .resolvePlatformSpecificImplementation<
  //           AndroidFlutterLocalNotificationsPlugin
  //         >();
  // await androidPlugin?.createNotificationChannel(channel);

  // final payload = 'route=%2Fcall&callId=${Uri.encodeComponent(callId)}';

  // const androidDetails = AndroidNotificationDetails(
  //   'high_importance_channel',
  //   'android_channel_name',
  //   channelDescription: 'Incoming call notifications',
  //   importance: Importance.max,
  //   priority: Priority.max,
  //   category: AndroidNotificationCategory.call,
  //   visibility: NotificationVisibility.public,
  //   fullScreenIntent: true,
  //   ongoing: true,
  //   autoCancel: false,
  //   timeoutAfter: 30000,
  //   playSound: true,
  // );
  // const details = NotificationDetails(android: androidDetails);
  // final notificationId = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  // await local.show(
  //   notificationId,
  //   'Incoming call',
  //   '$callerName is calling',
  //   details,
  //   payload: payload,
  // );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  final push = PushService(baseUrl);

  Future<void> _initAndroidCallkitPermissions() async {
    if (!Platform.isAndroid) return;

    try {
      await FlutterCallkitIncoming.requestNotificationPermission({
        "title": "Notification permission",
        "rationaleMessagePermission":
            "Notification permission is required, to show notification.",
        "postNotificationMessageRequired":
            "Notification permission is required, Please allow notification permission from setting.",
      });
    } catch (_) {}

    try {
      final canUseFullScreenIntent =
          await FlutterCallkitIncoming.canUseFullScreenIntent();
      if (canUseFullScreenIntent != true) {
        await FlutterCallkitIncoming.requestFullIntentPermission();
      }
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _initAndroidCallkitPermissions();
      await push.init();
      await push.initTapHandler();
    });
  }

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      // initialRoute: MainScreen.name
      home: DevicePickerScreen(),
      getPages: AppPages.pages,
    );
  }
}

class AppPages {
  static final List<GetPage<dynamic>> pages = [
    GetPage(name: MainScreen.name, page: () => const MainScreen()),
    GetPage(name: DetailScreen.name, page: () => const DetailScreen()),
  ];
}
