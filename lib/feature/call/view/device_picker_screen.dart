import 'package:fcm_test/feature/call/controller/device_picker_controller.dart';
import 'package:fcm_test/feature/call/controller/call_session_controller.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import 'call_screen.dart';

/// View that shows registered target devices and allows call initiation.
///
/// Business state is provided by [DevicePickerController].
class DevicePickerScreen extends GetView<DevicePickerController> {
  const DevicePickerScreen({super.key});

  Future<void> _startCall(String calleeDeviceId) async {
    final callId = await controller.startCall(calleeDeviceId);
    if (callId == null || callId.isEmpty) return;

    final tag = CallScreen.buildControllerTag(callId);

    await Get.to(
      () => CallScreen(callId: callId, isCaller: true, controllerTag: tag),
      binding: BindingsBuilder(() {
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
          return const Center(child: CircularProgressIndicator());
        }

        if (error != null) {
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
