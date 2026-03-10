import 'package:flutter/material.dart';

/// 라우트 테스트용 임시 메인 화면.
class MainScreen extends StatelessWidget {
  static String name = '/';
  const MainScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            // 현재 메인 플로우가 아니라 최소 UI만 둔다.
            children: [Text('Main')],
          ),
        ),
      ),
    );
  }
}
