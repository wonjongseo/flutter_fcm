import Flutter
import UIKit
import PushKit


/// AppDelegate는 앱 시작 시점 + 시스템 이벤트(푸시 수신 등)의 관문.
/// 여기서 PushKit 등록(VoIP token 받기)과
/// VoIP 푸시 수신 시 CallKit 띄우는 처리를 한다.
@main
@objc class AppDelegate: FlutterAppDelegate, PKPushRegistryDelegate {

    /// PushKit 레지스트리(VoIP 푸시를 받기 위한 객체)
    private var voipRegistry: PKPushRegistry?

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {

 
        // 1) Flutter와 통신할 MethodChannel 준비
        //    - 네이티브에서 Flutter로 이벤트를 보내려면
        //      FlutterViewController의 binaryMessenger가 필요하다.
        if let controller = window?.rootViewController as? FlutterViewController {
            let channel = FlutterMethodChannel(
                name: "voip_bridge",
                binaryMessenger: controller.binaryMessenger
            )

            // VoipBridge에 채널 등록
            VoipBridge.shared.setChannel(channel)

            // Flutter -> iOS로 호출하는 메서드 처리
            channel.setMethodCallHandler { call, result in
                switch call.method {

                case "end_call":
                    // Flutter가 "uuid를 가진 통화 종료"를 요청할 때 사용
                    if let args = call.arguments as? [String: Any],
                       let uuidStr = args["uuid"] as? String,
                       let uuid = UUID(uuidString: uuidStr) {
                        CallKitManager.shared.endCall(uuid: uuid)
                    }
                    result(true)

                case "start_outgoing_call":
                    if let args = call.arguments as? [String: Any],
                       let callId = args["callId"] as? String {
                        let handle = (args["handle"] as? String) ?? "Outgoing call"
                        let uuid = CallKitManager.shared.startOutgoingCall(callId: callId, handle: handle)
                        result(uuid?.uuidString ?? "")
                    } else {
                        result("")
                    }

                case "outgoing_connected":
                    if let args = call.arguments as? [String: Any],
                       let callId = args["callId"] as? String {
                        CallKitManager.shared.reportOutgoingConnected(callId: callId)
                    }
                    result(true)

                case "end_call_by_call_id":
                    if let args = call.arguments as? [String: Any],
                       let callId = args["callId"] as? String {
                        CallKitManager.shared.endCall(callId: callId)
                    }
                    result(true)

                default:
                    result(FlutterMethodNotImplemented)
                }
            }
        }

        // 2) PushKit 등록 (VoIP 토큰을 받기 위해 필요)
        setupVoipPush()

        // 3) Flutter 초기화 계속 진행
        GeneratedPluginRegistrant.register(with: self)
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }
    
    
    /// PushKit(VoIP push)를 받기 위한 등록
       private func setupVoipPush() {
           let registry = PKPushRegistry(queue: DispatchQueue.main)
           registry.delegate = self

           // desiredPushTypes에 .voIP를 넣으면 iOS가 VoIP 토큰을 발급한다.
           registry.desiredPushTypes = [.voIP]

           self.voipRegistry = registry
       }
    
    // MARK: - PKPushRegistryDelegate

      /// (중요) VoIP 토큰이 발급/갱신될 때 호출됨
      /// - 이 토큰을 서버에 저장해둬야,
      ///   서버가 APNs로 VoIP Push를 보내서 앱을 깨울 수 있다.
      func pushRegistry(
          _ registry: PKPushRegistry,
          didUpdate pushCredentials: PKPushCredentials,
          for type: PKPushType
      ) {
          guard type == .voIP else { return }

          // token(Data)을 hex 문자열로 변환
          let tokenData = pushCredentials.token
          let token = tokenData.map { String(format: "%02x", $0) }.joined()

          print("✅ VoIP token: \(token)")

          // Flutter로 보내서(Dio로) Express 서버에 저장시키자
          VoipBridge.shared.send(event: "voip_token", data: [
              "token": token
          ])
      }
    
    /// VoIP 토큰이 무효화될 때 호출됨(드물지만 대응)
       func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
           guard type == .voIP else { return }
           print("⚠️ VoIP token invalidated")
           VoipBridge.shared.send(event: "voip_token_invalid", data: [:])
       }
    
    /// (가장 중요) VoIP 푸시가 실제로 도착했을 때 호출됨
        /// - 여기서 payload를 읽고 CallKit incoming을 띄운다.
        func pushRegistry(
            _ registry: PKPushRegistry,
            didReceiveIncomingPushWith payload: PKPushPayload,
            for type: PKPushType,
            completion: @escaping () -> Void
        ) {
            guard type == .voIP else { completion(); return }

            let dict = payload.dictionaryPayload

            // 서버가 VoIP push payload에 넣어준 값들
            // (서버 구현 단계에서 callId/callerName을 넣어 보낼 예정)
            let callId = (dict["callId"] as? String) ?? ""
            let callerName = (dict["callerName"] as? String) ?? "Unknown"

            print("📩 VoIP push received callId=\(callId) caller=\(callerName) payload=\(dict)")

            // 1) CallKit 화면 띄우기
            let uuid = CallKitManager.shared.reportIncomingCall(
                callId: callId,
                callerName: callerName
            )

            // 2) Flutter에도 알려서(선택) 화면 준비/로그/시그널링 준비 등을 할 수 있게 함
            VoipBridge.shared.send(event: "incoming", data: [
                "uuid": uuid.uuidString,
                "callId": callId,
                "callerName": callerName
            ])

            // 반드시 completion 호출 (iOS가 "처리 끝"으로 판단)
            completion()
        }
    
}
