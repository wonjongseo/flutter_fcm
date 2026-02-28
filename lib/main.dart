import 'dart:io';

import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';
import 'push_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

  // 예: http://192.168.0.10:3000
  final push = PushService(
    Platform.isIOS ? 'http://192.168.0.10:3000' : "http://10.0.2.2:3000",
  );
  await push.init();

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      home: Scaffold(body: Center(child: Text('FCM Ready'))),
    );
  }
}

// import 'package:fcm_test/firebase_options.dart';
// import 'package:firebase_core/firebase_core.dart';
// import 'package:firebase_messaging/firebase_messaging.dart';
// import 'package:flutter/material.dart';

// //앱 시작 시 권한 요청 + 토큰 얻기 + 리스너
// class PushInit {
//   static Future<void> init() async {
//     final messaging = FirebaseMessaging.instance;

//     // Request Ios Permission
//     final settings = await messaging.requestPermission(
//       alert: true,
//       badge: true,
//       sound: true,
//     );

//     final fcmToken = await messaging.getToken();
//     print('fcmToken : ${fcmToken}');

//     // 포그라운드 수신
//     FirebaseMessaging.onMessage.listen((RemoteMessage msg) {
//       print("onMsg : ${msg.notification?.title} / ${msg.notification?.body}");
//       print('data : ${msg.data}');
//       // 포그라운드에서 "알림 UI"까지 띄우려면 local_notifications 등을 추가로 사용
//     });

//     // 알림을 탭 해서 앱이 열릴 때
//     FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage msg) {
//       print("onMsg : ${msg.notification?.title} / ${msg.notification?.body}");
//       print('onMsgOpenedApp: ${msg.data}');
//     });
//   }
// }

// @pragma('vm:entry-point')
// Future<void> fcmBackgroundHandler(RemoteMessage message) async {
//   await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

//   // 여기서 message.data처리
// }

// void main() async {
//   WidgetsFlutterBinding.ensureInitialized();
//   await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);

//   FirebaseMessaging.onBackgroundMessage(fcmBackgroundHandler);

//   runApp(const MyApp());
// }

// class MyApp extends StatelessWidget {
//   const MyApp({super.key});

//   @override
//   Widget build(BuildContext context) {
//     return MaterialApp(
//       title: 'Flutter Demo',
//       theme: ThemeData(
//         colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
//       ),
//       home: const MyHomePage(title: 'Flutter Demo Home Page'),
//     );
//   }
// }

// class MyHomePage extends StatefulWidget {
//   const MyHomePage({super.key, required this.title});

//   final String title;

//   @override
//   State<MyHomePage> createState() => _MyHomePageState();
// }

// class _MyHomePageState extends State<MyHomePage> {
//   int _counter = 0;

//   void _incrementCounter() {
//     setState(() {
//       _counter++;
//     });
//   }

//   @override
//   Widget build(BuildContext context) {
//     return Scaffold(
//       appBar: AppBar(
//         backgroundColor: Theme.of(context).colorScheme.inversePrimary,

//         title: Text(widget.title),
//       ),
//       body: Center(
//         child: Column(
//           mainAxisAlignment: MainAxisAlignment.center,
//           children: <Widget>[
//             const Text('You have pushed the button this many times:'),
//             Text(
//               '$_counter',
//               style: Theme.of(context).textTheme.headlineMedium,
//             ),
//           ],
//         ),
//       ),
//       floatingActionButton: FloatingActionButton(
//         onPressed: _incrementCounter,
//         tooltip: 'Increment',
//         child: const Icon(Icons.add),
//       ),
//     );
//   }
// }
