import 'dart:io';

import 'package:fcm_test/app_config.dart';
import 'package:fcm_test/app_binding.dart';
import 'package:fcm_test/feature/call/view/device_picker_screen.dart';
import 'package:fcm_test/feature/detail/screen/detail_screen.dart';
import 'package:fcm_test/feature/main/screen/main_screen.dart';
import 'package:fcm_test/feature/push/controller/push_background_handler.dart';
import 'package:fcm_test/feature/push/controller/push_controller.dart';
import 'package:fcm_test/feature/push/repository/push_token_repository.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'firebase_options.dart';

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
  /// App-level push controller.
  /// Kept in root state so it lives as long as the app UI tree.
  late final PushController _pushController;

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
    _pushController = PushController(
      repository: PushTokenRepository(serverBaseUrl: AppConfig.serverBaseUrl),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _initAndroidCallkitPermissions();
      await _pushController.init();
      await _pushController.initTapHandler();
    });
  }

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      initialBinding: AppBinding(),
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
