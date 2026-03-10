import 'package:fcm_test/feature/call/controller/call_session_controller.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

/// 태그 기반 [CallSessionController]에 바인딩되는 통화 화면.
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

  /// 통화별 컨트롤러를 찾기 위한 고정 태그 형식.
  static String buildControllerTag(String callId) => 'call:$callId';

  @override
  CallSessionController get controller =>
      Get.find<CallSessionController>(tag: controllerTag);

  /// 통화를 종료하고, 정리가 완료되면 현재 라우트를 닫는다.
  Future<void> _endCallAndClose() async {
    final ok = await controller.endCall();
    if (!ok) return;
    if (Get.key.currentState?.canPop() == true) {
      Get.back();
    }
  }

  /// 통화 초기화를 1회 수행하고 실패 시 스낵바로 안내한다.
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
    // 첫 프레임 후 1회 시작한다. 중복 시작은 컨트롤러 내부에서 방지한다.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _startIfNeeded(context);
    });

    return WillPopScope(
      // 시스템/앱바 뒤로가기 시에도 반드시 종료 로직을 먼저 수행한다.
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
            final inputPath = controller.inputRecordingPath.value ?? '';
            final outputPath = controller.outputRecordingPath.value ?? '';

            return Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(controller.status.value, textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    onPressed: () async {
                      if (controller.isRecording.value) {
                        await controller.stopRecording();
                        return;
                      }

                      final ok = await controller.startRecording();
                      if (!ok && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('녹음 시작에 실패했습니다.')),
                        );
                      }
                    },
                    icon: Icon(
                      controller.isRecording.value ? Icons.stop : Icons.mic,
                    ),
                    label: Text(
                      controller.isRecording.value ? '녹음 중지' : '녹음 시작',
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (inputPath.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => controller.playRecording(inputPath),
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('내 목소리 재생'),
                    ),
                  if (outputPath.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => controller.playRecording(outputPath),
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('상대 목소리 재생'),
                    ),
                  if (controller.isPlayingRecording.value)
                    TextButton.icon(
                      onPressed: controller.stopRecordingPlayback,
                      icon: const Icon(Icons.stop),
                      label: const Text('재생 중지'),
                    ),
                ],
              ),
            );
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
