import 'package:dio/dio.dart';

/// Server API repository for call-related REST endpoints.
class CallApiRepository {
  CallApiRepository({required this.serverBaseUrl, Dio? dio})
    : _dio = dio ?? Dio();

  final String serverBaseUrl;
  final Dio _dio;

  /// Returns available registered tokens grouped by device id.
  Future<({Map<String, dynamic> voipByDeviceId, Map<String, dynamic> fcmByDeviceId})>
  fetchRegisteredDevices() async {
    final resp = await _dio.get('$serverBaseUrl/tokens');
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

  /// Start a call and return generated callId.
  Future<String> startCall({
    required String calleeDeviceId,
    required String callerName,
  }) async {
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
