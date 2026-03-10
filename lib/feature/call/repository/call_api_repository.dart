import 'package:dio/dio.dart';

/// 통화 관련 REST 엔드포인트를 호출하는 서버 API 저장소.
class CallApiRepository {
  CallApiRepository({required this.serverBaseUrl, Dio? dio})
    : _dio = dio ?? Dio();

  final String serverBaseUrl;
  final Dio _dio;

  /// deviceId 기준으로 정리된 등록 토큰 목록을 반환한다.
  Future<({Map<String, dynamic> voipByDeviceId, Map<String, dynamic> fcmByDeviceId})>
  fetchRegisteredDevices() async {
    final resp = await _dio.get('$serverBaseUrl/tokens');
    // 백엔드 응답 타입이 예상과 다를 때를 대비한 방어적 파싱.
    final data = resp.data is Map
        ? Map<String, dynamic>.from(resp.data as Map)
        : <String, dynamic>{};

    final voip = data['voipByDeviceId'];
    final fcm = data['fcmByDeviceId'];

    final voipByDeviceId = voip is Map
        ? Map<String, dynamic>.from(voip)
        : <String, dynamic>{};
    final fcmByDeviceId = fcm is Map
        ? Map<String, dynamic>.from(fcm)
        : <String, dynamic>{};

    return (
      voipByDeviceId: voipByDeviceId,
      fcmByDeviceId: fcmByDeviceId,
    );
  }

  /// 통화를 시작하고 생성된 callId를 반환한다.
  Future<String> startCall({
    required String calleeDeviceId,
    required String callerName,
  }) async {
    // 백엔드에서 call 문서를 만들고 수신 알림 푸시를 전송한다.
    final resp = await _dio.post(
      '$serverBaseUrl/call/start',
      data: <String, dynamic>{
        'callerName': callerName,
        'calleeDeviceId': calleeDeviceId,
      },
    );

    final data = resp.data is Map
        ? Map<String, dynamic>.from(resp.data as Map)
        : <String, dynamic>{};
    final callId = (data['callId'] ?? '').toString();

    if (callId.isEmpty) {
      throw Exception('callId missing in response: $data');
    }

    return callId;
  }
}
