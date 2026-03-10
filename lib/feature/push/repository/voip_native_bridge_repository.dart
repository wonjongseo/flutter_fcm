import 'package:flutter/services.dart';

/// iOS 네이티브(MethodChannel)로부터 오는 이벤트를 받는 클래스.
/// - iOS에서 VoIP 토큰 발급됨 -> voip_token 이벤트
/// - VoIP 푸시 수신됨 -> incoming 이벤트
/// - 사용자가 CallKit에서 수락 -> call_accept 이벤트
/// - 종료/거절 -> call_end 이벤트
class VoipNativeBridge {
  static const _ch = MethodChannel('voip_bridge');

  /// iOS 이벤트 수신 시작
  static void startListening({
    required void Function(String token) onVoipToken,
    required void Function(Map<String, dynamic> data) onIncoming,
    required void Function(Map<String, dynamic> data) onAccept,
    required void Function(Map<String, dynamic> data) onEnd,
  }) {
    _ch.setMethodCallHandler((call) async {
      // iOS에서 보내는 메서드 이름은 "voip_event"로 통일해둠
      if (call.method != 'voip_event') return;

      final args = Map<String, dynamic>.from(call.arguments as Map);
      final event = args['event'] as String;
      final data = Map<String, dynamic>.from(args['data'] as Map? ?? {});

      switch (event) {
        case 'voip_token':
          // 이 토큰을 서버에 저장해야 "전화 인입"을 깨울 수 있음
          onVoipToken(data['token']?.toString() ?? '');
          break;

        case 'incoming':
          // VoIP push 도착 -> CallKit incoming이 뜬 상태
          onIncoming(data);
          break;

        case 'call_accept':
          // 사용자가 수락 -> 여기서 WebRTC 연결 시작(다음 단계)
          onAccept(data);
          break;

        case 'call_end':
          // 거절/종료
          onEnd(data);
          break;
      }
    });
  }

  /// Flutter -> iOS : uuid로 CallKit 통화를 종료시키고 싶을 때 사용
  static Future<void> endCallByUuid(String uuid) async {
    await _ch.invokeMethod('end_call', {'uuid': uuid});
  }

  /// Flutter -> iOS : callId 기반으로 CallKit 발신 통화를 시작한다.
  /// 반환값은 iOS CallKit UUID 문자열(실패 시 null).
  static Future<String?> startOutgoingCall({
    required String callId,
    String handle = 'Outgoing call',
  }) async {
    final result = await _ch.invokeMethod<dynamic>('start_outgoing_call', {
      'callId': callId,
      'handle': handle,
    });
    final uuid = result?.toString() ?? '';
    if (uuid.isEmpty) return null;
    return uuid;
  }

  /// Flutter -> iOS : 발신 통화가 connected 상태가 되었음을 CallKit에 반영한다.
  static Future<void> reportOutgoingConnected(String callId) async {
    await _ch.invokeMethod('outgoing_connected', {'callId': callId});
  }

  /// Flutter -> iOS : callId 기반으로 CallKit 통화를 종료한다.
  static Future<void> endCallByCallId(String callId) async {
    await _ch.invokeMethod('end_call_by_call_id', {'callId': callId});
  }
}
