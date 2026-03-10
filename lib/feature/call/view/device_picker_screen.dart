import 'package:fcm_test/feature/call/controller/device_picker_controller.dart';
import 'package:fcm_test/feature/call/controller/call_session_controller.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import 'call_screen.dart';

/// 등록된 대상 디바이스를 보여주고 통화 시작을 제공하는 화면.
///
/// 비즈니스 상태는 [DevicePickerController]가 제공한다.
class DevicePickerScreen extends GetView<DevicePickerController> {
  const DevicePickerScreen({super.key});

  /// 서버에 통화를 생성하고 발신자 화면을 연다.
  Future<void> _startCall(String calleeDeviceId) async {
    final callId = await controller.startCall(calleeDeviceId);
    if (callId == null || callId.isEmpty) return;

    final tag = CallScreen.buildControllerTag(callId);

    await Get.to(
      () => CallScreen(callId: callId, isCaller: true, controllerTag: tag),
      binding: BindingsBuilder(() {
        // callId마다 컨트롤러 인스턴스를 하나만 유지한다.
        if (!Get.isRegistered<CallSessionController>(tag: tag)) {
          Get.put(
            CallSessionController(callId: callId, isCaller: true),
            tag: tag,
          );
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Select device to call'),
        actions: <Widget>[
          Obx(() {
            return IconButton(
              // 이미 요청 중이면 새로고침을 비활성화한다.
              onPressed: controller.loading ? null : controller.loadTokens,
              icon: const Icon(Icons.refresh),
            );
          }),
        ],
      ),
      body: Obx(() {
        final allDeviceIds = controller.sortedDeviceIds;
        final loading = controller.loading;
        final error = controller.error;
        final voipByDeviceId = controller.voipByDeviceId;
        final fcmByDeviceId = controller.fcmByDeviceId;

        if (loading) {
          // 최초 진입/새로고침 로딩 상태.
          return const Center(child: CircularProgressIndicator());
        }

        if (error != null) {
          // API 에러 상태 + 재시도 버튼.
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(error, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    onPressed: controller.loadTokens,
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          );
        }

        if (allDeviceIds.isEmpty) {
          // 백엔드에 등록된 토큰이 아직 없는 상태.
          return const Center(
            child: Text(
              'No device tokens registered yet.\n(Launch iOS/Android app first)',
            ),
          );
        }

        return ListView.separated(
          itemCount: allDeviceIds.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final deviceId = allDeviceIds[index];
            final hasVoip = voipByDeviceId.containsKey(deviceId);
            final hasFcm = fcmByDeviceId.containsKey(deviceId);
            // 둘 다 있으면 iOS PushKit 경로를 의미하는 VoIP 라벨을 우선 표시.
            final token = (hasVoip
                        ? voipByDeviceId[deviceId]
                        : fcmByDeviceId[deviceId])
                    ?.toString() ??
                '';
            final platformHint = hasVoip
                ? 'iOS (VoIP)'
                : hasFcm
                    ? 'Android/iOS (FCM)'
                    : 'Unknown';

            final shortToken = token.length > 16
                ? '${token.substring(0, 8)}...${token.substring(token.length - 8)}'
                : token;

            return ListTile(
              title: Text(deviceId),
              subtitle: Text('$platformHint\n$shortToken'),
              isThreeLine: true,
              trailing: ElevatedButton(
                onPressed: loading ? null : () => _startCall(deviceId),
                child: const Text('Call'),
              ),
            );
          },
        );
      }),
    );
  }
}
