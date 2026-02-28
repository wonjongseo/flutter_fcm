//
//  CallKitManager.swift
//  Runner
//
//  Created by Jongseo Won on 2/28/26.
//

import Foundation
import CallKit
import AVFoundation

final class CallKitManager: NSObject, CXProviderDelegate {
    
    static let shared = CallKitManager()
    
    
    /// 시스템 전화 UI를 띄우기 위한 Provider
    private var provider: CXProvider!

    /// CallKit 액션(종료 등)을 요청할 때 사용하는 컨트롤러
    private let callController = CXCallController()

    /// CallKit은 통화를 UUID로 관리한다.
    /// 그런데 서버/시그널링에서는 callId 같은 문자열로 관리하는 경우가 많다.
    /// 그래서 "uuid ↔ callId" 매핑을 저장해둔다.
    private var callIdByUUID: [UUID: String] = [:]
    
    private override init() {
        super.init()
        
        // CallKit 화면 설정
        let config = CXProviderConfiguration(localizedName: "MyVoIP")
        
        // 영상 통화를 지원할건지
        config.supportsVideo = false
        
        // 동시에 여러 통화를 지원할지
        config.maximumCallsPerCallGroup = 1
        config.maximumCallGroups = 1
        
        
        config.supportedHandleTypes = [.generic]
        
        // 최근 통화에 남길지
        config.includesCallsInRecents = false
        
        provider = CXProvider(configuration: config)
        provider.setDelegate(self, queue: nil) // queue == nil 메인큐에서 진행
    }
    
    /// (중요) PushKit으로 "전화가 왔다"는 걸 받았을 때 호출
    /// -> CallKit Incoming Call 화면을 띄운다.
    ///
    /// - Parameters:
    ///   - callId: 서버/시그널링에서 사용하는 통화 ID
    ///   - callerName: 화면에 표시할 발신자 이름
    /// - Returns: CallKit이 관리할 통화 UUID
    func reportIncomingCall(callId: String, callerName: String) -> UUID {
           let uuid = UUID()

           // 나중에 "수락/종료" 이벤트에서 callId가 필요하니까 저장
           callIdByUUID[uuid] = callId

           // 화면에 표시할 정보 설정
           let update = CXCallUpdate()
           update.remoteHandle = CXHandle(type: .generic, value: callerName)
           update.hasVideo = false

           // 실제로 Incoming Call 화면 띄우기
           provider.reportNewIncomingCall(with: uuid, update: update) { error in
               if let error = error {
                   print("❌ reportNewIncomingCall error: \(error)")
               } else {
                   print("✅ Incoming call reported: uuid=\(uuid), callId=\(callId)")
               }
           }

           return uuid
       }
    
    /// Flutter에서 "통화를 종료하고 싶다" 같은 요청이 오면
    /// CallKit 쪽에도 종료를 알려서 시스템 UI를 닫게 할 수 있다.
    func endCall(uuid: UUID) {
        let action = CXEndCallAction(call: uuid)
        let tx = CXTransaction(action: action)

        callController.request(tx) { error in
            if let error = error {
                print("❌ endCall tx error: \(error)")
            }
        }
    }
    
   
    // MARK: - CXProviderDelegate (사용자 버튼 이벤트가 여기로 들어옴)

    func providerDidReset(_ provider: CXProvider) {
        // 예: 시스템이 provider를 리셋한 경우
        print("providerDidReset")
        callIdByUUID.removeAll()
    }
    
    
    /// 사용자가 "수락(Answer)" 버튼을 눌렀을 때 호출됨
    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        let uuid = action.callUUID
        let callId = callIdByUUID[uuid] ?? ""

        print("✅ Answer tapped uuid=\(uuid) callId=\(callId)")

        // 이제 실제 통화 연결(WebRTC 등)을 시작해야 한다.
        // 그건 Flutter쪽이 담당하니까, Flutter로 이벤트를 전달한다.
        VoipBridge.shared.send(event: "call_accept", data: [
            "uuid": uuid.uuidString,
            "callId": callId
        ])

        // CallKit에게 "수락 처리 완료"를 알려야 UI가 진행된다.
        action.fulfill()
    }
    
    
    /// 사용자가 "거절/종료(End)" 버튼을 눌렀을 때 호출됨
        func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
            let uuid = action.callUUID
            let callId = callIdByUUID[uuid] ?? ""

            print("✅ End tapped uuid=\(uuid) callId=\(callId)")

            // Flutter로도 종료 이벤트 전달
            VoipBridge.shared.send(event: "call_end", data: [
                "uuid": uuid.uuidString,
                "callId": callId
            ])

            // 매핑 제거
            callIdByUUID.removeValue(forKey: uuid)

            // CallKit 종료 완료
            action.fulfill()
        }
    
    /// CallKit이 오디오 세션을 "활성화" 했을 때 호출됨
    /// - WebRTC 오디오를 이 시점에 켜면 타이밍이 안정적인 경우가 많다.
    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        print("didActivate audioSession")
        VoipBridge.shared.send(event: "audio_activated", data: [:])
    }

    /// 오디오 세션 "비활성화"
    func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        print("didDeactivate audioSession")
        VoipBridge.shared.send(event: "audio_deactivated", data: [:])
    }
}
