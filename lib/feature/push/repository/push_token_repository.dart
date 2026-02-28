import 'dart:io';

import 'package:dio/dio.dart';

/// Server API repository for device token registration.
///
/// Responsibilities:
/// 1. Register FCM token for Android/iOS.
/// 2. Register VoIP token for iOS PushKit.
class PushTokenRepository {
  PushTokenRepository({required this.serverBaseUrl, Dio? dio})
    : _dio = dio ?? Dio();

  final String serverBaseUrl;
  final Dio _dio;

  /// Returns deterministic test device id used by this sample app.
  String currentDeviceId() => Platform.isIOS ? 'test-ios' : 'test-aos';

  /// Register an FCM token so server can send data notifications.
  Future<void> registerFcmToken(String token) async {
    if (token.isEmpty) return;

    await _dio.post(
      '$serverBaseUrl/register',
      data: <String, dynamic>{
        'token': token,
        'platform': Platform.isIOS ? 'ios' : 'android',
        'deviceId': currentDeviceId(),
      },
      options: Options(headers: const <String, String>{'Content-Type': 'application/json'}),
    );
  }

  /// Register an iOS VoIP token used by APNs PushKit.
  Future<void> registerVoipToken(String voipToken) async {
    if (voipToken.isEmpty) return;

    await _dio.post(
      '$serverBaseUrl/register-voip',
      data: <String, dynamic>{
        'token': voipToken,
        'platform': 'ios',
        'deviceId': currentDeviceId(),
      },
      options: Options(headers: const <String, String>{'Content-Type': 'application/json'}),
    );
  }
}
