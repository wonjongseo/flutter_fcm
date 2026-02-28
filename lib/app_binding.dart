import 'package:fcm_test/app_config.dart';
import 'package:fcm_test/feature/call/controller/device_picker_controller.dart';
import 'package:fcm_test/feature/call/repository/call_api_repository.dart';
import 'package:get/get.dart';

/// Global dependency registration for app-level singletons.
class AppBinding extends Bindings {
  @override
  void dependencies() {
    Get.lazyPut<CallApiRepository>(
      () => CallApiRepository(serverBaseUrl: AppConfig.serverBaseUrl),
      fenix: true,
    );

    Get.lazyPut<DevicePickerController>(
      () => DevicePickerController(repository: Get.find<CallApiRepository>()),
      fenix: true,
    );
  }
}
