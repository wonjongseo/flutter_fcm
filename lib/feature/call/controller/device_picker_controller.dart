import 'package:get/get.dart';

import '../repository/call_api_repository.dart';

/// 디바이스 선택 화면용 컨트롤러.
///
/// 역할:
/// 1. 서버에서 등록된 대상 디바이스 목록 조회
/// 2. 선택한 디바이스로 통화 시작 요청
/// 3. 로딩/에러/뷰 모델 상태 노출
class DevicePickerController extends GetxController {
  DevicePickerController({required CallApiRepository repository})
    : _repository = repository;

  final CallApiRepository _repository;

  /// 토큰 조회/통화 시작 요청이 진행 중이면 true.
  final RxBool _loading = false.obs;
  /// 사용자에게 표시할 마지막 에러 메시지.
  final RxnString _error = RxnString();
  /// deviceId 기준으로 보관한 PushKit(VoIP) 토큰 목록.
  final RxMap<String, dynamic> _voipByDeviceId = <String, dynamic>{}.obs;
  /// deviceId 기준으로 보관한 FCM 토큰 목록.
  final RxMap<String, dynamic> _fcmByDeviceId = <String, dynamic>{}.obs;

  bool get loading => _loading.value;
  String? get error => _error.value;
  Map<String, dynamic> get voipByDeviceId => _voipByDeviceId;
  Map<String, dynamic> get fcmByDeviceId => _fcmByDeviceId;

  List<String> get sortedDeviceIds {
    // 두 토큰 맵의 키를 합쳐, 전체 대상 디바이스를 한 번씩만 노출한다.
    final ids = {..._voipByDeviceId.keys, ..._fcmByDeviceId.keys}.toList();
    ids.sort((a, b) => a.compareTo(b));
    return ids;
  }

  @override
  void onInit() {
    super.onInit();
    loadTokens();
  }

  /// 백엔드에서 최신 토큰 맵을 가져온다.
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

  /// 서버에 통화 생성을 요청하고 생성된 callId를 반환한다.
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
