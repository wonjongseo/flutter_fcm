//
//  VoipBridge.swift
//  Runner
//
//  Created by Jongseo Won on 2/28/26.
//

import Foundation
import Flutter

final class VoipBridge {
    
    static let shared = VoipBridge()
    
    private var channel: FlutterMethodChannel?
    
    private init() {}
    
    func setChannel(_ channel: FlutterMethodChannel) {
        self.channel = channel
    }
    
    func send(event: String, data: [String:Any]) {
        guard let channel else { return }
        
        channel.invokeMethod("voip_event", arguments: [
            "event" : event,
            "data" : data
        ])
    }
}
