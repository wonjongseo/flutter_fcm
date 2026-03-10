import 'dart:io';

import 'package:fcm_test/feature/call/repository/webrtc_signaling_repository.dart';
import 'package:fcm_test/feature/push/repository/voip_native_bridge_repository.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

/// 통화 세션 시작 결과.
enum CallStartResult { started, microphoneDenied, failed }

/// 단일 통화 세션 생명주기를 관리하는 컨트롤러.
///
/// 역할:
/// 1. 권한 요청 및 시그널링 초기화
/// 2. 플랫폼 통화 UI 연동 시작/종료
/// 3. 화면 표시용 상태 텍스트 노출
class CallSessionController extends GetxController {
  CallSessionController({
    required this.callId,
    required this.isCaller,
    this.callUuid,
  });

  final String callId;
  final bool isCaller;

  /// iOS 네이티브 CallKit UUID(VoIP 수락 경로로 진입 시 전달됨).
  final String? callUuid;

  /// 연결 진행/디버깅용 상태 텍스트.
  final RxString status = 'init...'.obs;

  /// 현재 통화의 활성 시그널링 세션.
  WebRtcSignaling? _signaling;

  /// 중복 종료 로직 실행 방지 플래그.
  bool _ending = false;

  /// 원격 상대가 이미 통화를 종료했는지 여부.
  bool _closedByRemote = false;

  /// Android 발신 시스템 통화 UI 중복 시작 방지 플래그.
  bool _androidSystemCallStarted = false;

  /// iOS 발신 시 생성된 CallKit UUID.
  String? _iosOutgoingCallUuid;

  /// start() 재진입 방지 플래그.
  bool _started = false;

  /// 디버깅 시 확인할 마지막 에러 문자열.
  String? _lastError;
  String? get lastError => _lastError;

  /// 통화 녹음 진행 여부.
  final RxBool isRecording = false.obs;

  /// 통화 녹음 재생 중 여부.
  final RxBool isPlayingRecording = false.obs;

  /// 내 마이크(INPUT) 녹음 파일 경로.
  final RxnString inputRecordingPath = RxnString();

  /// 상대 음성(OUTPUT) 녹음 파일 경로.
  final RxnString outputRecordingPath = RxnString();

  MediaRecorder? _inputRecorder;
  MediaRecorder? _outputRecorder;
  final AudioPlayer _recordingPlayer = AudioPlayer();

  /// WebRTC 세션을 시작하고 상태 변경 콜백을 등록한다.
  Future<CallStartResult> start() async {
    if (_started) return CallStartResult.started;
    _started = true;

    try {
      final micStatus = await Permission.microphone.request();
      // Android에서 마이크 권한이 없으면 시작을 중단한다.
      // iOS는 보통 이 시점 이전에 권한 흐름이 처리된다.
      if (Platform.isAndroid && !micStatus.isGranted) {
        _started = false;
        return CallStartResult.microphoneDenied;
      }

      status.value = '1) create peer connection...';
      final signaling = WebRtcSignaling(callId: callId, isCaller: isCaller);
      _signaling = signaling;

      await signaling.init();
      // Android 발신 통화면 네이티브 통화 UI(칩/알림)를 표시한다.
      await _startAndroidSystemCallIfNeeded();
      await _startIosOutgoingSystemCallIfNeeded();

      if (isCaller) {
        status.value = '2) create offer & save to Firestore...';
        await signaling.createOfferAndSave();
        status.value = '3) ringing... (waiting answer)';
      } else {
        status.value = '2) waiting offer... (will auto-answer)';
      }

      signaling.setOnConnectionState((state) async {
        status.value = 'conn: $state';
        // Android 시스템 통화 UI 상태를 connected로 갱신한다.
        if (Platform.isAndroid &&
            state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          await FlutterCallkitIncoming.setCallConnected(callId);
        }
        if (Platform.isIOS &&
            isCaller &&
            state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
          await VoipNativeBridge.reportOutgoingConnected(callId);
        }
      });

      signaling.setOnCallEnded(() async {
        _closedByRemote = true;
        status.value = 'ended by remote';
        // 원격 종료 시 시스템 통화 UI도 함께 정리한다.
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

  /// 현재 통화를 종료하고 원격 피어에 종료 상태를 전파한다.
  Future<bool> endCall() async {
    if (_ending || _closedByRemote) return true;
    _ending = true;

    final signaling = _signaling;
    _signaling = null;

    if (isRecording.value) {
      await stopRecording();
    }

    await _endSystemCallUiIfNeeded();

    try {
      // notifyRemote=true면 Firestore status=ended로 상대와 동기화한다.
      await signaling?.hangup(notifyRemote: true);
      return true;
    } catch (e) {
      _lastError = '$e';
      status.value = 'end failed: $e';
      _ending = false;
      return false;
    }
  }

  @override
  void onInit() {
    super.onInit();
    _recordingPlayer.onPlayerComplete.listen((_) {
      isPlayingRecording.value = false;
    });
  }

  @override
  void onClose() {
    if (isRecording.value) {
      stopRecording();
    }
    _recordingPlayer.dispose();
    super.onClose();
  }

  Future<void> _endSystemCallUiIfNeeded() async {
    if (Platform.isAndroid) {
      try {
        await FlutterCallkitIncoming.endCall(callId);
      } catch (_) {}
      return;
    }

    if (Platform.isIOS) {
      final uuid = callUuid ?? _iosOutgoingCallUuid;
      if (uuid != null && uuid.isNotEmpty) {
        try {
          // UUID 기준으로 iOS 네이티브 CallKit UI를 종료한다.
          await VoipNativeBridge.endCallByUuid(uuid);
        } catch (_) {}
      } else {
        try {
          await VoipNativeBridge.endCallByCallId(callId);
        } catch (_) {}
      }
    }
  }

  Future<void> _startAndroidSystemCallIfNeeded() async {
    if (!Platform.isAndroid) return;
    if (!isCaller) return;
    if (_androidSystemCallStarted) return;

    // Android 네이티브 발신 통화 UI 설정.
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

  Future<void> _startIosOutgoingSystemCallIfNeeded() async {
    if (!Platform.isIOS) return;
    if (!isCaller) return;
    if ((_iosOutgoingCallUuid ?? '').isNotEmpty) return;

    try {
      _iosOutgoingCallUuid = await VoipNativeBridge.startOutgoingCall(
        callId: callId,
        handle: 'Outgoing call',
      );
    } catch (_) {}
  }

  /// INPUT(내 마이크) + OUTPUT(상대 음성) 두 채널을 각각 로컬 파일로 녹음 시작.
  Future<bool> startRecording() async {
    if (isRecording.value) return true;

    try {
      final dir = await getApplicationDocumentsDirectory();
      final recordingsDir = Directory('${dir.path}/recordings');
      if (!await recordingsDir.exists()) {
        await recordingsDir.create(recursive: true);
      }

      final ts = DateTime.now().millisecondsSinceEpoch;
      // Android/iOS 기본 플레이어 호환성을 위해 m4a 확장자를 사용한다.
      final inputPath = '${recordingsDir.path}/${callId}_${ts}_input.m4a';
      final outputPath = '${recordingsDir.path}/${callId}_${ts}_output.m4a';

      final inputRecorder = MediaRecorder();
      final outputRecorder = MediaRecorder();

      await inputRecorder.start(
        inputPath,
        audioChannel: RecorderAudioChannel.INPUT,
      );
      await outputRecorder.start(
        outputPath,
        audioChannel: RecorderAudioChannel.OUTPUT,
      );

      _inputRecorder = inputRecorder;
      _outputRecorder = outputRecorder;
      inputRecordingPath.value = inputPath;
      outputRecordingPath.value = outputPath;
      isRecording.value = true;
      status.value = '녹음 중...';
      return true;
    } catch (e) {
      _lastError = 'record start failed: $e';
      status.value = '녹음 시작 실패: $e';
      try {
        await _inputRecorder?.stop();
      } catch (_) {}
      try {
        await _outputRecorder?.stop();
      } catch (_) {}
      _inputRecorder = null;
      _outputRecorder = null;
      isRecording.value = false;
      return false;
    }
  }

  /// 현재 진행 중인 로컬 녹음을 종료한다.
  Future<void> stopRecording() async {
    if (!isRecording.value) return;

    try {
      await _inputRecorder?.stop();
    } catch (_) {}
    try {
      await _outputRecorder?.stop();
    } catch (_) {}

    _inputRecorder = null;
    _outputRecorder = null;
    isRecording.value = false;
    status.value = '녹음 종료';
  }

  /// 저장된 녹음 파일을 앱 내에서 재생한다.
  Future<void> playRecording(String path) async {
    if (path.isEmpty) return;
    final file = File(path);
    if (!await file.exists()) {
      status.value = '녹음 파일을 찾을 수 없습니다.';
      return;
    }

    final size = await file.length();
    if (size <= 0) {
      status.value = '녹음 파일이 비어 있습니다.';
      return;
    }

    try {
      await _recordingPlayer.stop();
      await _recordingPlayer.play(DeviceFileSource(path));
      isPlayingRecording.value = true;
    } catch (e) {
      _lastError = 'record play failed: $e';
      status.value = '녹음 재생 실패: $e';
      isPlayingRecording.value = false;
    }
  }

  /// 녹음 파일 재생을 중지한다.
  Future<void> stopRecordingPlayback() async {
    await _recordingPlayer.stop();
    isPlayingRecording.value = false;
  }

  void _closeCallRouteIfPossible() {
    // 현재 통화 라우트가 열려 있으면 닫는다.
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
