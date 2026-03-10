import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// 푸시 라우트 payload로 진입하는 예시 상세 화면.
class DetailScreen extends StatefulWidget {
  static String name = '/detail';
  const DetailScreen({super.key});

  @override
  State<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends State<DetailScreen> {
  /// 라우트 인자에서 꺼낸 ID.
  String id = '';

  @override
  void initState() {
    getId();
    super.initState();
  }

  /// Get.arguments에서 `id`를 읽어 화면 텍스트를 갱신한다.
  void getId() {
    final arguments = Get.arguments;

    id = arguments['id'] ?? '';
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [Text('Detail id= ${id}')],
          ),
        ),
      ),
    );
  }
}
