// Auden — iOS port of Yahel0506/Auden (fork of BitChord)
// Licensed under the GNU General Public License v3.0 (GPL-3.0).

import AVFoundation
import AVKit
import Foundation
import SwiftUI

public struct AudioOutputRoute: Equatable, Sendable {
    public let name: String
    public let symbolName: String
    public let isExternal: Bool

    public init(name: String, symbolName: String, isExternal: Bool) {
        self.name = name
        self.symbolName = symbolName
        self.isExternal = isExternal
    }
}

@MainActor
public final class AudioOutputMonitor: ObservableObject {
    @Published public private(set) var currentRoute: AudioOutputRoute

    private var observer: NSObjectProtocol?

    public init() {
        self.currentRoute = Self.readCurrentRoute()
        self.observer = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.currentRoute = Self.readCurrentRoute()
            }
        }
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    public func refresh() {
        currentRoute = Self.readCurrentRoute()
    }

    public static func readCurrentRoute() -> AudioOutputRoute {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        guard let port = outputs.first else {
            return AudioOutputRoute(name: "Este iPhone", symbolName: "iphone", isExternal: false)
        }
        return classify(portType: port.portType, portName: port.portName)
    }

    public static func classify(portType: AVAudioSession.Port, portName: String) -> AudioOutputRoute {
        switch portType {
        case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE:
            let lower = portName.lowercased()
            let symbol = lower.contains("airpods") ? "airpodspro" : "beats.headphones"
            return AudioOutputRoute(name: portName.isEmpty ? "Bluetooth" : portName, symbolName: symbol, isExternal: true)
        case .headphones:
            return AudioOutputRoute(name: "Auriculares con cable", symbolName: "headphones", isExternal: true)
        case .usbAudio:
            let label = portName.isEmpty ? "Audio USB" : portName
            return AudioOutputRoute(name: label, symbolName: "cable.connector", isExternal: true)
        case .airPlay:
            return AudioOutputRoute(name: portName.isEmpty ? "AirPlay" : portName, symbolName: "airplayaudio", isExternal: true)
        case .HDMI:
            return AudioOutputRoute(name: portName.isEmpty ? "HDMI" : portName, symbolName: "tv.and.mediabox", isExternal: true)
        case .carAudio:
            return AudioOutputRoute(name: portName.isEmpty ? "Coche" : portName, symbolName: "car.fill", isExternal: true)
        case .builtInReceiver, .builtInSpeaker:
            return AudioOutputRoute(name: "Este iPhone", symbolName: "iphone", isExternal: false)
        default:
            let label = portName.isEmpty ? "Salida de audio" : portName
            return AudioOutputRoute(name: label, symbolName: "hifispeaker.fill", isExternal: portType != .builtInSpeaker)
        }
    }
}

public struct AirPlayRoutePickerView: UIViewRepresentable {
    public let tintColor: UIColor

    public init(tintColor: UIColor) {
        self.tintColor = tintColor
    }

    public func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = tintColor
        picker.activeTintColor = tintColor
        picker.prioritizesVideoDevices = false
        return picker
    }

    public func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
        uiView.activeTintColor = tintColor
    }
}
