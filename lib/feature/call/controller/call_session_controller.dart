import 'dart:io';

import 'package:fcm_test/feature/call/repository/webrtc_signaling_repository.dart';
import 'package:fcm_test/feature/push/repository/voip_native_bridge_repository.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:get/get.dart';
import 'package:permission_handler/permission_handler.dart';

/// Result of call session startup.
enum CallStartResult { started, microphoneDenied, failed }

/// Controller that owns a single call session lifecycle.
///
/// Responsibilities:
/// 1. Request permissions and initialize signaling.
/// 2. Start/stop platform call UI integration.
/// 3. Expose current status text to view.
class CallSessionController extends GetxController {
  CallSessionController({
    required this.callId,
    required this.isCaller,
    this.callUuid,
  });

  final String callId;
  final bool isCaller;
  final String? callUuid;

  final RxString status = 'init...'.obs;

  WebRtcSignaling? _signaling;
  bool _ending = false;
  bool _closedByRemote = false;
  bool _androidSystemCallStarted = false;
  bool _started = false;

  String? _lastError;
  String? get lastError => _lastError;

  /// Starts WebRTC session and subscribes to state updates.
  Future<CallStartResult> start() async {
    if (_started) return CallStartResult.started;
    _started = true;

    try {
      final micStatus = await Permission.microphone.request();
      if (Platform.isAndroid && !micStatus.isGranted) {
        _started = false;
        return CallStartResult.microphoneDenied;
      }

      status.value = '1) create peer connection...';
      final signaling = WebRtcSignaling(callId: callId, isCaller: isCaller);
      _signaling = signaling;

      await signaling.init();
      await _startAndroidSystemCallIfNeeded();

      if (isCaller) {
        status.value = '2) create offer & save to Firestore...';
        await signaling.createOfferAndSave();
        status.value = '3) ringing... (waiting answer)';
      } else {
        status.value = '2) waiting offer... (will auto-answer)';
      }

      signaling.setOnConnectionState((state) async {
        status.value = 'conn: $state';
        if (Platform.isAndroid &&
            state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          await FlutterCallkitIncoming.setCallConnected(callId);
        }
      });

      signaling.setOnCallEnded(() async {
        _closedByRemote = true;
        status.value = 'ended by remote';
        await _endSystemCallUiIfNeeded();
        _closeCallRouteIfPossible();
      });

      return CallStartResult.started;
    } catch (e) {
      _lastError = '$e';
      status.value = 'Call init failed: $e';
      _started = false;
      return CallStartResult.failed;
    }
  }

  /// Ends current call and propagates ended state to remote peer.
  Future<bool> endCall() async {
    if (_ending || _closedByRemote) return true;
    _ending = true;

    final signaling = _signaling;
    _signaling = null;

    await _endSystemCallUiIfNeeded();

    try {
      await signaling?.hangup(notifyRemote: true);
      return true;
    } catch (e) {
      _lastError = '$e';
      status.value = 'end failed: $e';
      _ending = false;
      return false;
    }
  }

  Future<void> _endSystemCallUiIfNeeded() async {
    if (Platform.isAndroid) {
      try {
        await FlutterCallkitIncoming.endCall(callId);
      } catch (_) {}
      return;
    }

    if (Platform.isIOS) {
      final uuid = callUuid;
      if (uuid != null && uuid.isNotEmpty) {
        try {
          await VoipNativeBridge.endCallByUuid(uuid);
        } catch (_) {}
      }
    }
  }

  Future<void> _startAndroidSystemCallIfNeeded() async {
    if (!Platform.isAndroid) return;
    if (!isCaller) return;
    if (_androidSystemCallStarted) return;

    final params = CallKitParams(
      id: callId,
      nameCaller: 'Outgoing call',
      appName: 'FCM Test',
      handle: 'Calling...',
      type: 0,
      extra: <String, dynamic>{'callId': callId, 'route': '/call'},
      callingNotification: const NotificationParams(
        showNotification: true,
        isShowCallback: true,
        subtitle: 'In call',
        callbackText: 'Return',
      ),
      android: const AndroidParams(
        isCustomNotification: true,
        incomingCallNotificationChannelName: 'Incoming Call',
        missedCallNotificationChannelName: 'Missed Call',
      ),
    );

    try {
      await FlutterCallkitIncoming.startCall(params);
      _androidSystemCallStarted = true;
    } catch (_) {}
  }

  void _closeCallRouteIfPossible() {
    if (Get.currentRoute.toLowerCase().contains('callscreen') ||
        Get.currentRoute == '/CallScreen') {
      if (Get.key.currentState?.canPop() == true) {
        Get.back();
      }
      return;
    }

    if (Get.key.currentState?.canPop() == true) {
      Get.back();
    }
  }
}
