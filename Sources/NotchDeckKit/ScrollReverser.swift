import AppKit
import ApplicationServices
import SwiftUI

/// 鼠标滚轮反向：触控板用自然滚动时，让普通滚轮鼠标保持传统方向（反过来也一样）。
/// 改写系统的滚动事件需要“辅助功能”权限。触控板和妙控鼠标不受影响。
final class ScrollReverser: ObservableObject {
    static let shared = ScrollReverser()
    private static let key = "reverseMouseScroll"

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.key)
            update(prompt: isEnabled)
        }
    }
    /// 已经打开，但还没拿到辅助功能权限。
    @Published private(set) var needsPermission = false

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var permissionTimer: Timer?

    private init() { isEnabled = UserDefaults.standard.bool(forKey: Self.key) }

    /// 启动时调用：上次开着就接着反向，不弹授权框。打开开关时才弹，系统框里能直接跳到设置。
    func start() { update(prompt: false) }

    private func update(prompt: Bool) {
        permissionTimer?.invalidate()
        permissionTimer = nil
        guard isEnabled else {
            removeTap()
            needsPermission = false
            return
        }
        guard tap == nil else { return }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        if AXIsProcessTrustedWithOptions(options), installTap() {
            needsPermission = false
            return
        }
        needsPermission = true
        // 在系统设置里打开权限后系统不会通知 App，只能隔一会儿看一次。
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard AXIsProcessTrusted() else { return }
            self?.update(prompt: false)
        }
    }

    private func installTap() -> Bool {
        let mask = CGEventMask(1) << CGEventType.scrollWheel.rawValue
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, _ in
            switch type {
            case .tapDisabledByTimeout, .tapDisabledByUserInput:
                // 系统觉得处理太慢时会停掉监听，要重新打开。
                if let tap = ScrollReverser.shared.tap { CGEvent.tapEnable(tap: tap, enable: true) }
            case .scrollWheel where ScrollReverser.isFromWheel(event):
                ScrollReverser.reverse(event)
            default:
                break
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: nil) else { return false }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.tap = tap
        self.source = source
        return true
    }

    private func removeTap() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        CFMachPortInvalidate(tap)
        self.tap = nil
        source = nil
    }

    /// 触控板和妙控鼠标的滚动带手势阶段（按下、滑动、惯性），普通滚轮没有。
    static func isFromWheel(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.scrollWheelEventScrollPhase) == 0
            && event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0
    }

    /// 上下、左右都反过来。先全部读出再写：改一个字段时系统可能顺带换算其他字段。
    static func reverse(_ event: CGEvent) {
        let lines: [CGEventField] = [.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2]
        let fixed: [CGEventField] = [.scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2]
        let points: [CGEventField] = [.scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2]
        let lineValues = lines.map(event.getIntegerValueField)
        let fixedValues = fixed.map(event.getDoubleValueField)
        let pointValues = points.map(event.getIntegerValueField)
        for (field, value) in zip(lines, lineValues) { event.setIntegerValueField(field, value: -value) }
        for (field, value) in zip(fixed, fixedValues) { event.setDoubleValueField(field, value: -value) }
        for (field, value) in zip(points, pointValues) { event.setIntegerValueField(field, value: -value) }
    }
}

/// 首页底部的滚轮反向开关。打开了但还没授权时图标变成黄色警告。
struct ScrollReverseButton: View {
    @ObservedObject private var reverser = ScrollReverser.shared

    var body: some View {
        Button { reverser.isEnabled.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: reverser.needsPermission ? "exclamationmark.triangle.fill" : reverser.isEnabled ? "computermouse.fill" : "computermouse")
                    .foregroundStyle(reverser.needsPermission ? Theme.orange : reverser.isEnabled ? Theme.blue : Theme.secondary)
                Text(L("滚轮反向")).font(.system(size: 13, weight: .medium)).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .capsuleFill(Theme.control)
        }
        .buttonStyle(.plain)
        .help(L("只反转普通滚轮鼠标的方向，触控板和妙控鼠标不变。需要在系统设置的“辅助功能”里允许 NotchDeck。"))
    }
}
