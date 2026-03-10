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

/// 앱 시작 지점.
/// 첫 위젯을 그리기 전에 Firebase 초기화와
/// FCM 백그라운드 핸들러 등록을 수행한다.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

  runApp(const MyApp());
}

/// 전역 푸시 설정과 내비게이션을 초기화하는 루트 위젯.
class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  /// 앱 전역 푸시 컨트롤러.
  /// 루트 상태에 유지해 앱 UI 생명주기 동안 함께 살아있게 한다.
  late final PushController _pushController;

  /// Android 13+에서 필요한 알림/전체화면 인텐트 권한을 요청한다.
  /// 수신 전화 형태(CallKit 스타일) UI 표시에 필요하다.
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
    // 앱 생명주기 동안 1회만 푸시 컨트롤러를 등록한다.
    _pushController = PushController(
      repository: PushTokenRepository(serverBaseUrl: AppConfig.serverBaseUrl),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // 첫 프레임 이후에 권한/네트워크 초기화를 시작해
      // 앱 시작 체감 성능 저하를 줄인다.
      await _initAndroidCallkitPermissions();
      await _pushController.init();
      await _pushController.initTapHandler();
    });
  }

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      // 앱 전역 바인딩: 저장소/컨트롤러를 한 번 등록한다.
      initialBinding: AppBinding(),
      // 이 샘플의 시작 화면은 디바이스 선택 화면이다.
      home: DevicePickerScreen(),
      // 푸시 딥링크 처리에 사용하는 네임드 라우트 목록.
      getPages: AppPages.pages,
    );
  }
}

/// GetX 네임드 내비게이션에서 사용하는 라우트 테이블.
class AppPages {
  static final List<GetPage<dynamic>> pages = [
    GetPage(name: MainScreen.name, page: () => const MainScreen()),
    GetPage(name: DetailScreen.name, page: () => const DetailScreen()),
  ];
}
