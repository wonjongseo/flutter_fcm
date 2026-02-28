import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// WebRTC 연결을 만들기 위한 "시그널링(Signaling) + PeerConnection" 래퍼.
///
/// ### WebRTC가 왜 시그널링이 필요하냐?
/// WebRTC는 "상대방을 어떻게 찾아가서 연결할지"를 스스로 결정 못함.
/// 그래서 두 기기가 아래 2가지를 교환해야 함:
///
/// 1) SDP (Session Description)
///   - offer / answer 로 교환되는 큰 텍스트
///   - "내가 어떤 코덱/오디오/트랜스포트 가능" 같은 협상 정보
///   - 쉽게 말해: "통화 규격 협상서"
///
/// 2) ICE candidate
///   - 네트워크 경로 후보들 (내 공인/사설 IP, 포트, TURN 경로 등)
///   - 여러 개가 순차적으로 생김(처음부터 다 나오지 않음)
///   - 쉽게 말해: "상대에게 들어올 수 있는 주소 후보 목록"
///
/// 우리는 Firebase(Firestore)를 "우편함"처럼 써서
/// offer/answer/candidate를 서로 교환한다.
class WebRtcSignaling {
  WebRtcSignaling({required this.callId, required this.isCaller});

  static Future<void> markEndedByCallId(
    String callId, {
    String endedBy = 'system',
  }) async {
    if (callId.isEmpty) return;
    await FirebaseFirestore.instance.collection('calls').doc(callId).set({
      'status': 'ended',
      'endedAt': FieldValue.serverTimestamp(),
      'endedBy': endedBy,
    }, SetOptions(merge: true));
  }

  /// 동일 통화를 식별하는 ID
  /// - 발신자가 만들고, 수신자는 그 callId로 들어와서 동일 문서를 구독한다.
  final String callId;

  /// 내가 발신자(caller)인지, 수신자(callee)인지
  /// - caller: offer를 만든다
  /// - callee: offer를 받아서 answer를 만든다
  final bool isCaller;

  final _db = FirebaseFirestore.instance;

  /// WebRTC의 핵심 객체: PeerConnection
  /// - 실제로 RTP/DTLS/ICE를 관리하고, 연결 상태를 만든다.
  RTCPeerConnection? _pc;

  /// 내 마이크(오디오) 스트림
  MediaStream? _localStream;
  bool _hasLocalDescription = false;
  bool _hasRemoteDescription = false;
  bool _isHangingUp = false;
  final List<RTCIceCandidate> _pendingRemoteCandidates = <RTCIceCandidate>[];

  /// Firestore 구독 해제용
  StreamSubscription? _callDocSub;
  StreamSubscription? _remoteCandidatesSub;
  void Function()? _onCallEnded;

  /// ICE 서버 목록
  /// - STUN: 내 공인 주소를 알아내는 용도(직접 연결 가능하면 direct)
  /// - TURN: direct가 안 될 때 중계(릴레이). 나중에 붙이자.
  final _iceServers = <Map<String, dynamic>>[
    {
      'urls': ['stun:stun.l.google.com:19302'],
    },
  ];

  /// calls/{callId} 문서 참조
  DocumentReference<Map<String, dynamic>> get _callRef =>
      _db.collection('calls').doc(callId);

  /// 내 candidate 저장 위치
  /// - caller면 callerCandidates
  /// - callee면 calleeCandidates
  CollectionReference<Map<String, dynamic>> get _localCandidatesRef =>
      _callRef.collection(isCaller ? 'callerCandidates' : 'calleeCandidates');

  /// 상대 candidate 읽는 위치 (내 반대)
  CollectionReference<Map<String, dynamic>> get _remoteCandidatesRef =>
      _callRef.collection(isCaller ? 'calleeCandidates' : 'callerCandidates');

  Future<void> _addOrQueueRemoteCandidate(RTCIceCandidate candidate) async {
    if (_pc == null) return;
    if (!_hasRemoteDescription) {
      _pendingRemoteCandidates.add(candidate);
      return;
    }
    await _pc!.addCandidate(candidate);
  }

  Future<void> _flushPendingRemoteCandidates() async {
    if (_pc == null || !_hasRemoteDescription) return;
    if (_pendingRemoteCandidates.isEmpty) return;
    final pending = List<RTCIceCandidate>.from(_pendingRemoteCandidates);
    _pendingRemoteCandidates.clear();
    for (final cand in pending) {
      await _pc!.addCandidate(cand);
    }
  }

  // ------------------------------------------------------------
  // 1) 초기화: PeerConnection 만들고, 마이크 트랙 붙이고, Firestore 구독 시작
  // ------------------------------------------------------------
  Future<void> init() async {
    // (A) PeerConnection 생성
    // - 여기서 ICE 서버, SDP semantics 같은 설정을 준다.
    _pc = await createPeerConnection({
      'iceServers': _iceServers,
      'sdpSemantics': 'unified-plan', // 최신 방식(대부분 unified-plan 사용)
    });

    // (B) 로컬 미디어(마이크) 얻기
    // - audio:true, video:false => 음성 통화
    _localStream = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': false,
    });

    // 기본 출력 장치를 수화기 쪽으로 두어 하울링을 줄인다.
    await Helper.setSpeakerphoneOn(false);

    // (C) 로컬 트랙을 PeerConnection에 추가
    // - addTrack을 해야 상대방에게 "나는 오디오를 보낼 거야"가 협상에 반영된다.
    for (final t in _localStream!.getTracks()) {
      await _pc!.addTrack(t, _localStream!);
    }

    // (D) ICE candidate가 생길 때마다 Firestore에 저장
    // - candidate는 여러 개가 시간차로 계속 발생한다.
    // - 상대방은 이 candidate를 받아서 addCandidate 해야 네트워크 경로가 완성된다.
    _pc!.onIceCandidate = (RTCIceCandidate? c) async {
      if (c == null) return;

      await _localCandidatesRef.add({
        'candidate': c.candidate,
        'sdpMid': c.sdpMid,
        'sdpMLineIndex': c.sdpMLineIndex,
        'ts': FieldValue.serverTimestamp(),
      });
    };

    // (E) 상대의 ICE candidate를 구독해서, 새로 생길 때마다 addCandidate
    // - 상대가 candidate를 Firestore에 추가(add)하면
    //   우리는 snapshots의 docChanges(add)로 받아서 addCandidate 한다.
    _remoteCandidatesSub = _remoteCandidatesRef.snapshots().listen((
      snap,
    ) async {
      for (final change in snap.docChanges) {
        if (change.type != DocumentChangeType.added) continue;
        final data = change.doc.data();
        if (data == null) continue;

        final cand = RTCIceCandidate(
          data['candidate'] as String?,
          data['sdpMid'] as String?,
          (data['sdpMLineIndex'] as num?)?.toInt(),
        );

        try {
          await _addOrQueueRemoteCandidate(cand);
        } catch (_) {}
      }
    });

    // (F) calls/{callId} 문서를 구독해서 offer/answer 흐름 처리
    // - 수신자(callee): offer가 들어오면 -> setRemote -> answer 만들고 저장
    // - 발신자(caller): answer가 들어오면 -> setRemote
    _callDocSub = _callRef.snapshots().listen((doc) async {
      final data = doc.data();
      if (data == null) return;

      // ✅ 0) 먼저 status를 본다 (종료 동기화)
      // 한쪽이 status=ended로 올리면, 다른 쪽도 자동으로 종료(hangup)하게 됨.
      final status = data['status']?.toString();
      if (status == 'ended') {
        _onCallEnded?.call();
        Future.microtask(() => hangup(notifyRemote: false));
        return; // 아래 offer/answer 로직 실행 안 함
      }

      // -----------------------
      // 수신자(callee) 로직:
      // offer가 생기면 setRemote -> answer 생성 -> 저장
      // -----------------------
      if (!isCaller && data['offer'] != null) {
        final offer = Map<String, dynamic>.from(data['offer']);

        // flutter_webrtc(Android)에서 getLocalDescription()가 null일 때 NPE가 날 수 있어
        // 상태는 로컬 플래그로 관리한다.
        if (_hasRemoteDescription && _hasLocalDescription) return;

        await _pc!.setRemoteDescription(
          RTCSessionDescription(offer['sdp'], offer['type']),
        );
        _hasRemoteDescription = true;
        await _flushPendingRemoteCandidates();

        // 2) answer 생성
        // - "offer를 보고 난 내 응답서"
        final answer = await _pc!.createAnswer();
        // 3) 내 answer를 "local description"으로 설정
        // - 이제 내 PC는 "내가 어떤 방식으로 통화할지" 확정된다.
        await _pc!.setLocalDescription(answer);
        _hasLocalDescription = true;

        // 4) Firestore에 answer 저장
        // - 발신자는 이 answer를 받아서 remote description으로 설정할 것이다.
        await _callRef.set({
          'answer': {'type': answer.type, 'sdp': answer.sdp},
          'status': 'accepted',
        }, SetOptions(merge: true));
      }

      // -----------------------
      // 발신자(caller) 로직:
      // answer가 생기면 setRemote
      // -----------------------
      if (isCaller && data['answer'] != null) {
        final answer = Map<String, dynamic>.from(data['answer']);

        if (!_hasRemoteDescription) {
          await _pc!.setRemoteDescription(
            RTCSessionDescription(answer['sdp'], answer['type']),
          );
          _hasRemoteDescription = true;
          await _flushPendingRemoteCandidates();
        }
      }
    });
  }

  // ------------------------------------------------------------
  // 2) 발신자 전용: offer 만들고 Firestore에 저장
  // ------------------------------------------------------------
  Future<void> createOfferAndSave() async {
    if (!isCaller) throw StateError('createOfferAndSave is caller-only');

    // (A) call 문서를 만들어두고 상태를 ringing으로 둔다.
    // - 수신자가 구독해서 이 문서를 보게 된다.
    await _callRef.set({
      'createdAt': FieldValue.serverTimestamp(),
      'status': 'ringing',
    }, SetOptions(merge: true));

    // (B) offer 생성
    // - "내가 통화 시작하고 싶다"라는 제안서
    final offer = await _pc!.createOffer();

    // (C) offer를 local description으로 설정
    // - 내 PC에 "내 offer 내용"을 반영
    await _pc!.setLocalDescription(offer);
    _hasLocalDescription = true;

    // (D) Firestore에 offer 저장
    // - 수신자는 이 offer를 보고 answer를 만든다.
    await _callRef.set({
      'offer': {'type': offer.type, 'sdp': offer.sdp},
    }, SetOptions(merge: true));
  }

  // ------------------------------------------------------------
  // 3) 연결 상태 변화 확인(디버깅용)
  // ------------------------------------------------------------
  void setOnConnectionState(
    void Function(RTCPeerConnectionState state) onState,
  ) {
    _pc?.onConnectionState = onState;
  }

  void setOnCallEnded(void Function() onCallEnded) {
    _onCallEnded = onCallEnded;
  }

  // ------------------------------------------------------------
  // 4) 종료/정리
  // ------------------------------------------------------------
  Future<void> hangup({bool notifyRemote = true}) async {
    if (_isHangingUp) return;
    _isHangingUp = true;

    // (A) Firestore 상태를 ended로(선택)
    // - 실서비스에서는 상대에게 종료를 알려야 하니 status를 기록하는 게 좋다.
    if (notifyRemote) {
      await _callRef.set({
        'status': 'ended',
        'endedAt': FieldValue.serverTimestamp(),
        'endedBy': isCaller ? 'caller' : 'callee',
      }, SetOptions(merge: true));
    }

    // (B) Firestore 구독 해제
    await _callDocSub?.cancel();
    await _remoteCandidatesSub?.cancel();

    // (C) 마이크 트랙 종료
    try {
      for (final t in _localStream?.getTracks() ?? []) {
        t.stop();
      }
      await _localStream?.dispose();
    } catch (_) {}

    // (D) PeerConnection 종료
    try {
      await _pc?.close();
      _pc?.dispose();
    } catch (_) {}

    _hasLocalDescription = false;
    _hasRemoteDescription = false;
    _pendingRemoteCandidates.clear();
    _onCallEnded = null;
    _isHangingUp = false;
  }
}
