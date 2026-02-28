import 'package:get/get.dart';

import '../repository/call_api_repository.dart';

/// Controller for device picker view.
///
/// Responsibilities:
/// 1. Load registered target device list from server.
/// 2. Start a call to selected device.
/// 3. Expose loading/error/view-model state.
class DevicePickerController extends GetxController {
  DevicePickerController({required CallApiRepository repository})
    : _repository = repository;

  final CallApiRepository _repository;

  final RxBool _loading = false.obs;
  final RxnString _error = RxnString();
  final RxMap<String, dynamic> _voipByDeviceId = <String, dynamic>{}.obs;
  final RxMap<String, dynamic> _fcmByDeviceId = <String, dynamic>{}.obs;

  bool get loading => _loading.value;
  String? get error => _error.value;
  Map<String, dynamic> get voipByDeviceId => _voipByDeviceId;
  Map<String, dynamic> get fcmByDeviceId => _fcmByDeviceId;

  List<String> get sortedDeviceIds {
    final ids = {..._voipByDeviceId.keys, ..._fcmByDeviceId.keys}.toList();
    ids.sort((a, b) => a.compareTo(b));
    return ids;
  }

  @override
  void onInit() {
    super.onInit();
    loadTokens();
  }

  /// Fetch latest token map from backend.
  Future<void> loadTokens() async {
    _setLoading(true);
    _error.value = null;

    try {
      final result = await _repository.fetchRegisteredDevices();
      _voipByDeviceId.assignAll(result.voipByDeviceId);
      _fcmByDeviceId.assignAll(result.fcmByDeviceId);
    } catch (e) {
      _error.value = 'Failed to load tokens: $e';
    } finally {
      _setLoading(false);
    }
  }

  /// Request server to create a call and return generated callId.
  Future<String?> startCall(String calleeDeviceId) async {
    _setLoading(true);
    _error.value = null;

    try {
      return await _repository.startCall(
        calleeDeviceId: calleeDeviceId,
        callerName: 'Caller',
      );
    } catch (e) {
      _error.value = 'Failed to start call: $e';
      return null;
    } finally {
      _setLoading(false);
    }
  }

  void _setLoading(bool value) {
    _loading.value = value;
  }
}
