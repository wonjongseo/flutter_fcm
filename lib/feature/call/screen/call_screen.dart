import 'dart:io';

import 'package:fcm_test/feature/service/voip_native_bridge.dart';
import 'package:fcm_test/feature/service/webrtc_signaling_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';

/// 테스트용 통화 화면
/// - isCaller=true  : 이 화면에서 offer를 만들고 ringing 상태로 들어감
/// - isCaller=false : offer를 기다렸다가 자동으로 answer 생성 (webrtc_signaling.dart 내부)
class CallScreen extends StatefulWidget {
  const CallScreen({
    super.key,
    required this.callId,
    required this.isCaller,
    this.callUuid,
  });

  final String callId;
  final bool isCaller;
  final String? callUuid;

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  WebRtcSignaling? signaling;
  String status = "init...";
  bool _ending = false;
  bool _closedByRemote = false;
  bool _uiClosed = false;
  bool _androidSystemCallStarted = false;

  Future<void> _endSystemCallUiIfNeeded() async {
    if (Platform.isAndroid) {
      try {
        await FlutterCallkitIncoming.endCall(widget.callId);
      } catch (_) {}
      return;
    }

    if (Platform.isIOS) {
      final uuid = widget.callUuid;
      if (uuid != null && uuid.isNotEmpty) {
        try {
          await VoipNativeBridge.endCallByUuid(uuid);
        } catch (_) {}
      }
    }
  }

  Future<void> _startAndroidSystemCallIfNeeded() async {
    if (!Platform.isAndroid) return;
    if (!widget.isCaller) return;
    if (_androidSystemCallStarted) return;

    final params = CallKitParams(
      id: widget.callId,
      nameCaller: 'Outgoing call',
      appName: 'FCM Test',
      handle: 'Calling...',
      type: 0,
      extra: <String, dynamic>{'callId': widget.callId, 'route': '/call'},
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

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final micStatus = await Permission.microphone.request();

      if (Platform.isAndroid && !micStatus.isGranted) {
        if (!mounted) return;
        setState(() => status = "Microphone permission denied");
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text("마이크 권한이 필요합니다. 설정에서 허용해주세요."),
            action: SnackBarAction(label: "설정", onPressed: openAppSettings),
          ),
        );
        return;
      }

      // 1) 시그널링/PeerConnection 준비
      setState(() => status = "1) create peer connection...");
      final s = WebRtcSignaling(
        callId: widget.callId,
        isCaller: widget.isCaller,
      );
      signaling = s;

      await s.init();
      await _startAndroidSystemCallIfNeeded();

      // 2) 발신자면 offer를 만들어 Firestore에 저장
      //    수신자면 offer가 Firestore에 올라오길 기다림(구독 중이라 자동 처리됨)
      if (widget.isCaller) {
        setState(() => status = "2) create offer & save to Firestore...");
        await s.createOfferAndSave();
        setState(() => status = "3) ringing... (waiting answer)");
      } else {
        setState(() => status = "2) waiting offer... (will auto-answer)");
      }

      // 3) 연결 상태 변화 표시 (디버깅용)
      s.setOnConnectionState((state) async {
        if (!mounted) return;
        setState(() => status = "conn: $state");
        if (Platform.isAndroid &&
            state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          await FlutterCallkitIncoming.setCallConnected(widget.callId);
        }
      });

      s.setOnCallEnded(() async {
        if (!mounted) return;
        _closedByRemote = true;
        setState(() => status = "ended by remote");
        await _endSystemCallUiIfNeeded();
        _closeScreenSafely();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => status = "Call init failed: $e");
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("마이크 권한을 허용한 뒤 다시 시도해주세요.")));
    }
  }

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _endCallAndClose() async {
    if (_ending) return;
    if (_closedByRemote) return;
    _ending = true;

    final s = signaling;
    signaling = null;

    await _endSystemCallUiIfNeeded();

    try {
      await s?.hangup(notifyRemote: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => status = "end failed: $e");
      _ending = false;
      return;
    }

    _closeScreenSafely();
  }

  void _closeScreenSafely() {
    if (!mounted || _uiClosed) return;
    _uiClosed = true;
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: () async {
        await _endCallAndClose();
        return false;
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            "Call ${widget.callId} (${widget.isCaller ? "Caller" : "Callee"})",
          ),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: _endCallAndClose,
          ),
        ),
        body: Center(child: Text(status, textAlign: TextAlign.center)),
        floatingActionButton: FloatingActionButton(
          // 통화 종료(정리)
          onPressed: _endCallAndClose,
          child: const Icon(Icons.call_end),
        ),
      ),
    );
  }
}
