import 'package:fcm_test/feature/call/controller/call_session_controller.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// Call screen bound to a tagged [CallSessionController].
class CallScreen extends GetView<CallSessionController> {
  const CallScreen({
    super.key,
    required this.callId,
    required this.isCaller,
    this.callUuid,
    required this.controllerTag,
  });

  final String callId;
  final bool isCaller;
  final String? callUuid;
  final String controllerTag;

  static String buildControllerTag(String callId) => 'call:$callId';

  @override
  CallSessionController get controller =>
      Get.find<CallSessionController>(tag: controllerTag);

  Future<void> _endCallAndClose() async {
    final ok = await controller.endCall();
    if (!ok) return;
    if (Get.key.currentState?.canPop() == true) {
      Get.back();
    }
  }

  Future<void> _startIfNeeded(BuildContext context) async {
    final result = await controller.start();

    if (result == CallStartResult.microphoneDenied) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('마이크 권한이 필요합니다. 설정에서 허용해주세요.')),
      );
      return;
    }

    if (result == CallStartResult.failed) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('통화 초기화에 실패했습니다. 다시 시도해주세요.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Start once after first frame. Guard is inside controller.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _startIfNeeded(context);
    });

    return WillPopScope(
      onWillPop: () async {
        await _endCallAndClose();
        return false;
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('Call $callId (${isCaller ? 'Caller' : 'Callee'})'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: _endCallAndClose,
          ),
        ),
        body: Center(
          child: Obx(() {
            return Text(controller.status.value, textAlign: TextAlign.center);
          }),
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: _endCallAndClose,
          child: const Icon(Icons.call_end),
        ),
      ),
    );
  }
}
