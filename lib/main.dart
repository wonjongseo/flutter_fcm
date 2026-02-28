import 'dart:io';

import 'package:fcm_test/feature/detail/screen/detail_screen.dart';
import 'package:fcm_test/feature/main/screen/main_screen.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'firebase_options.dart';
import 'push_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  // 예: http://192.168.0.10:3000
  final push = PushService(
    Platform.isIOS ? 'http://10.18.42.223:3000' : "http://10.0.2.2:3000",
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await push.init();
      await push.initTapHandler();
    });
  }

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      initialRoute: MainScreen.name,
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
