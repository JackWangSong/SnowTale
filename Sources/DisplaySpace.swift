import Cocoa

/// 桌面（Space）查询：某块显示器当前所在桌面、某个窗口属于哪些桌面。
/// 使用系统私有 CGS 接口（与 CoreDock 一样经 dlsym 动态获取），缺失时返回 nil，调用方回退到不依赖桌面信息的旧逻辑。
enum DisplaySpace {
    private typealias ConnFn = @convention(c) () -> Int32
    private typealias CurrentSpaceFn = @convention(c) (Int32, CFString) -> UInt64
    private typealias SpacesForWindowsFn = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    private static let handle = UnsafeMutableRawPointer(bitPattern: -2)
    private static let conn: ConnFn? = dlsym(handle, "CGSMainConnectionID").map { unsafeBitCast($0, to: ConnFn.self) }
    private static let currentSpaceFn: CurrentSpaceFn? = dlsym(handle, "CGSManagedDisplayGetCurrentSpace").map { unsafeBitCast($0, to: CurrentSpaceFn.self) }
    private static let spacesForWindowsFn: SpacesForWindowsFn? = dlsym(handle, "CGSCopySpacesForWindows").map { unsafeBitCast($0, to: SpacesForWindowsFn.self) }

    /// 显示器当前所在桌面 ID
    static func current(for screen: NSScreen?) -> UInt64? {
        guard let conn = conn, let currentSpaceFn = currentSpaceFn,
              let n = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(n.uint32Value)?.takeRetainedValue(),
              let uuidStr = CFUUIDCreateString(nil, uuid) else { return nil }
        let id = currentSpaceFn(conn(), uuidStr)
        return id == 0 ? nil : id
    }

    /// 窗口所属的全部桌面 ID（「所有桌面」窗口会返回多个）；查询失败返回 nil
    static func spaces(forWindow windowID: Int) -> Set<UInt64>? {
        guard let conn = conn, let fn = spacesForWindowsFn,
              let arr = fn(conn(), 7, [windowID] as CFArray)?.takeRetainedValue() as? [NSNumber] else { return nil }
        return Set(arr.map { $0.uint64Value })
    }
}
