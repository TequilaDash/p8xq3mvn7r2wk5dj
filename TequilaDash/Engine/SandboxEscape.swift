import Foundation

/// Errors that can occur while consuming or releasing a sandbox extension
/// for a container path via the bad_query primitive.
enum SandboxEscapeError: Error, LocalizedError {
    case notAbsolutePath
    case targetMissing
    case resolveFailed
    case queryCreateFailed
    case outsideSandbox
    case kernelRejected
    case asprintfFailed
    case unknown(code: Int64)
    case invalidHandle

    var errorDescription: String? {
        switch self {
        case .notAbsolutePath:
            return "The provided path is not an absolute path."
        case .targetMissing:
            return "The target path does not exist on this device."
        case .resolveFailed:
            return "Failed to resolve containermanager symbols."
        case .queryCreateFailed:
            return "Failed to create the container query."
        case .outsideSandbox:
            return "The path lies outside containermanager's sandbox."
        case .kernelRejected:
            return "The kernel refused to issue a sandbox extension."
        case .asprintfFailed:
            return "Failed to build the query part string."
        case .unknown(let code):
            return "Unknown sandbox error (code \(code))."
        case .invalidHandle:
            return "Attempted to use an invalid sandbox handle."
        }
    }
}

/// Thin, type-safe wrapper around the `bad_query` C primitive. All access to
/// another app's container must go through this type so that handles are
/// tracked and released deterministically.
final class SandboxEscape {

    /// An opaque, positive handle representing a live sandbox extension.
    struct Handle: Hashable {
        let raw: Int64
    }

    private var liveHandles: Set<Int64> = []
    private let lock = NSLock()

    // 本仓适配 (M37d): 用后即弃 —— 全部实例登记, 切后台一次性释放所有扩展句柄.
    private static let instanceLock = NSLock()
    // 由 instanceLock 保护; nonisolated(unsafe) 只告知编译器该不变式 (Swift 6 严格并发).
    nonisolated(unsafe) private static var instances: [ObjectIdentifier: () -> Int] = [:]

    private static func trackInstance(_ instance: SandboxEscape) {
        instanceLock.lock()
        defer { instanceLock.unlock() }
        instances[ObjectIdentifier(instance)] = { [weak instance] in instance?.releaseAll() ?? 0 }
    }

    /// 释放所有实例持有的沙盒扩展句柄, 返回释放数量.
    @discardableResult
    static func releaseAllInstances(reason: String) -> Int {
        instanceLock.lock()
        let releasers = Array(instances.values)
        instanceLock.unlock()
        var total = 0
        for release in releasers { total += release() }
        if total > 0 {
            ExploitLogger.shared.log("sandbox 扩展句柄已全部释放 count=\(total) reason=\(reason)")
        }
        return total
    }

    /// 释放本实例的全部句柄 (内部, 供静态清扫调用).
    private func releaseAll() -> Int {
        lock.lock()
        let handles = liveHandles
        liveHandles.removeAll()
        lock.unlock()
        guard !handles.isEmpty else { return 0 }
        for raw in handles {
            ExploitRegistry.all.first?.releaseExtension(raw)
        }
        return handles.count
    }

    init() {
        Self.trackInstance(self)
    }

    /// Consume a sandbox extension for `path`.
    /// - Parameters:
    ///   - path: Absolute path inside another app's container.
    ///   - groupIdentifier: Optional app-group identifier (iOS 26 App Group route).
    ///   - isGroup: Whether the target is an App Group container.
    ///   - create: When `true`, skip the existence (`lstat`) pre-check. Used by
    ///     diagnostics that probe paths whose UUID is not yet known.
    /// - Returns: A `Handle` that must later be passed to `release(_:)`.
    /// - Throws: `SandboxEscapeError` on failure.
    func consume(
        path: String,
        groupIdentifier: String? = nil,
        isGroup: Bool = false,
        create: Bool = false
    ) throws -> Handle {
        // **不再直接调 `bad_query`** —— 交给漏洞利用注册表.
        //
        // 这是"把 bad_query 真正独立出来"的关键一步：以前取消勾选只影响「列目录」
        // （`BadQueryExploit.paths`），而**取沙盒扩展**这条能力仍写死在这里，
        // 于是勾不勾选都不影响实际行为 —— 用户实测指出过这一点.
        // 现在两条能力都归 `BadQueryExploit`，勾选才真正控制全部.
        //
        // 取第一个非 nil 的结果：`nil` = 该漏洞利用没执行（被关掉），继续试下一个；
        // 负数 = 执行了但被内核拒绝（iOS 26 常见 -4），同样继续试下一个漏洞利用.
        let raw = ExploitRegistry.enabled()
            .shuffled()
            .compactMap { $0.consumeExtension(path: path,
                                              groupIdentifier: groupIdentifier,
                                              isGroup: isGroup,
                                              create: create) }
            .first(where: { $0 >= 0 })

        guard let raw else {
            // 没有任何已启用的漏洞利用能给出句柄（用户全关 / 全被内核拒绝）.
            let kinds = ExploitRegistry.enabled().map(\.kind.title).joined(separator: ",")
            ExploitLogger.shared.log("consume 全部失败 path=\(path) enabled=[\(kinds)]")
            throw SandboxEscapeError.kernelRejected
        }

        lock.lock()
        liveHandles.insert(raw)
        lock.unlock()
        return Handle(raw: raw)
    }

    /// Release a previously consumed handle. Safe to call multiple times.
    func release(_ handle: Handle) {
        guard handle.raw >= 0 else { return }
        lock.lock()
        let removed = liveHandles.remove(handle.raw)
        lock.unlock()
        guard removed != nil else { return }
        // 同样经注册表释放.用 `all`（不是 `enabled()`）——
        // 释放是清理动作，不该因为用户中途取消勾选而泄漏句柄.
        ExploitRegistry.all.first?.releaseExtension(handle.raw)
    }

    /// Number of currently live (consumed, not yet released) handles.
    var liveHandleCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return liveHandles.count
    }

    /// Convenience scoped accessor: consumes a handle, runs `body`, always releases.
    @discardableResult
    func withHandle<T>(
        for path: String,
        groupIdentifier: String? = nil,
        isGroup: Bool = false,
        _ body: (Handle) throws -> T
    ) throws -> T {
        let handle = try consume(path: path, groupIdentifier: groupIdentifier, isGroup: isGroup)
        defer { release(handle) }
        return try body(handle)
    }

    private static func error(from code: Int64) -> SandboxEscapeError {
        switch code {
        case -255: return .notAbsolutePath
        case -254: return .targetMissing
        case -1:   return .resolveFailed
        case -2:   return .queryCreateFailed
        case -3:   return .outsideSandbox
        case -4:   return .kernelRejected
        case -5:   return .asprintfFailed
        default:   return .unknown(code: code)
        }
    }
}
