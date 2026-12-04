/**
 * AltEngineHost.swift — JavaScriptCore host for the AltNative iOS shell.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * Runs the SAME two bundles the Android/desktop shells run — the Birr
 * BrowserEngine bundle (globalThis.BirrEngine) and the AltNative app bundle
 * (globalThis.AltApp {mount, onEvent, navigate, openApp}) — inside
 * JavaScriptCore, the iOS system standalone JS VM. There is NO WebView:
 * JSC evaluates; the AltApplier materializes real UIKit views from patches.
 *
 * birrHost surface (compatible with the Android/desktop contract):
 *   patch(json), now(), log(m), httpFetch(url, options) -> Promise,
 *   readAsset(name) -> string|null, storageGet/Set/Delete/Keys,
 *   encodeUtf8(s)/decodeUtf8(buffer), capabilities/isCapabilityGranted.
 */

import Foundation
import JavaScriptCore
import UIKit

final class AltEngineHost {
    private let context: JSContext
    private let applier: AltApplier
    private let storage: AltFileStorage
    private let capabilities: Set<String> = ["network", "storage", "events"]
    private var timers: [Int: Timer] = [:]
    private var nextTimerID = 0

    init(container: UIView) {
        let storageDir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("imuslim-alt", isDirectory: true)
        self.storage = AltFileStorage(directory: storageDir)
        self.applier = AltApplier(container: container)
        self.context = JSContext()!

        installGlue()
        installTimers()

        // Event wiring: UIKit events -> AltApp.onEvent(JSON).
        applier.onUIEvent = { [weak self] target, type, value in
            self?.dispatchUIEvent(target: target, type: type, value: value)
        }
    }

    /// Boot: integrity gate first (refuses on any mismatch), then bundles.
    func boot(completion: @escaping (String?) -> Void) {
        let integrityFailure = AltIntegrityGate.verify(bundle: Bundle.main)
        if let failure = integrityFailure {
            completion(failure)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            autoreleasepool {
                guard let engineBundle = self.readAssetString("birr-engine.js"),
                      let appBundle = self.readAssetString("alt-app.js") else {
                    DispatchQueue.main.async { completion("missing engine or app bundle") }
                    return
                }
                self.context.evaluateScript(engineBundle, withSourceURL: URL(string: "birr-engine.js"))
                self.context.evaluateScript(appBundle, withSourceURL: URL(string: "alt-app.js"))
                let altApp = self.context.globalObject.objectForKeyedSubscript("AltApp")
                let hasAltApp = !(altApp?.isUndefined ?? true)
                DispatchQueue.main.async {
                    if !hasAltApp {
                        completion("alt-app.js did not define the global AltApp object")
                        return
                    }
                    _ = self.context.evaluateScript("AltApp.mount(birrHost)")
                    let exception = self.context.exception
                    completion(exception?.toString())
                }
            }
        }
    }

    func navigate(_ url: String) {
        let quoted = jsonQuoted(url)
        context.evaluateScript("if (typeof AltApp !== 'undefined' && AltApp.navigate) { AltApp.navigate(\(quoted)); }")
    }

    private func dispatchUIEvent(target: String, type: String, value: String?) {
        let payload = "{\"target\":\(jsonQuoted(target)),\"type\":\(jsonQuoted(type)),\"value\":\(value.map(jsonQuoted) ?? "null")}"
        let quoted = jsonQuoted(payload)
        context.evaluateScript("if (typeof AltApp !== 'undefined' && AltApp.onEvent) { AltApp.onEvent(\(quoted)); }")
    }

    // ---------------- host glue ----------------

    private func installGlue() {
        let host = JSValue(newObjectIn: context)!
        let ctx = context

        host.setObject({ [weak self] (json: Any) in
            self?.applier.applyPatches(json as? String ?? "[]")
        }, forKeyedSubscript: "patch")

        host.setObject({ Date().timeIntervalSince1970 * 1000.0 }, forKeyedSubscript: "now")

        host.setObject({ (message: Any) in
            NSLog("[birrHost] %@", message as? String ?? "")
        }, forKeyedSubscript: "log")

        host.setObject({ [weak self] (name: Any, payload: Any) in
            NSLog("[hostEvent] %@ %@", name as? String ?? "", payload as? String ?? "")
        }, forKeyedSubscript: "event")

        host.setObject(capabilities.map { $0 }.sorted(), forKeyedSubscript: "capabilities")
        host.setObject({ [weak self] (name: Any) in
            (self?.capabilities.contains(name as? String ?? "") ?? false)
        }, forKeyedSubscript: "isCapabilityGranted")

        host.setObject({ [weak self] (name: Any) in
            self?.readAssetString(name as? String ?? "")
        }, forKeyedSubscript: "readAsset")

        host.setObject({ [weak self] (key: Any) -> Any in
            guard let self = self else { return JSValue(undefinedIn: ctx) }
            if let value = self.storage.get(key as? String ?? "") {
                return value
            }
            return JSValue(undefinedIn: ctx)
        }, forKeyedSubscript: "storageGet")

        host.setObject({ [weak self] (key: Any, value: Any) in
            self?.storage.set(key as? String ?? "", value as? String ?? "")
        }, forKeyedSubscript: "storageSet")

        host.setObject({ [weak self] (key: Any) in
            self?.storage.delete(key as? String ?? "")
        }, forKeyedSubscript: "storageDelete")

        host.setObject({ [weak self] (prefix: Any) in
            (self?.storage.keys(prefix as? String ?? "") ?? [])
        }, forKeyedSubscript: "storageKeys")

        host.setObject({ (s: Any) in (s as? String ?? "").data(using: .utf8) ?? Data() },
                       forKeyedSubscript: "encodeUtf8")
        host.setObject({ (data: Any) in
            guard let d = data as? Data else { return "" }
            return String(data: d, encoding: .utf8) ?? ""
        }, forKeyedSubscript: "decodeUtf8")

        // httpFetch: real URLSession fetch resolving a JS Promise (platform TLS).
        host.setObject({ [weak self] (url: Any, options: Any) -> Any in
            guard let promise = JSValue(newPromiseIn: ctx, fromExecutor: { (_, _) in }) else {
                return JSValue(undefinedIn: ctx)
            }
            self?.performFetch(url: url as? String ?? "", options: options, promise: promise)
            return promise
        }, forKeyedSubscript: "httpFetch")

        context.globalObject.setObject(host, forKeyedSubscript: "birrHost")
    }

    private func performFetch(url: String, options: Any?, promise: JSValue) {
        guard capabilities.contains("network") else {
            promise.invokeMethod("reject", withArguments: [
                ["code": "PERMISSION_DENIED", "message": "network capability not granted"],
            ])
            return
        }
        var request = URLRequest(url: URL(string: url) ?? URL(string: "about:invalid")!)
        if let opts = options as? [String: Any] {
            let method = (opts["method"] as? String ?? "GET").uppercased()
            if ["GET", "HEAD", "POST"].contains(method) {
                request.httpMethod = method
            }
            if let headers = opts["headers"] as? [String: String] {
                for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
            }
            if let bodyText = opts["bodyText"] as? String, method == "POST" {
                request.httpBody = bodyText.data(using: .utf8)
            }
        }
        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error {
                promise.invokeMethod("reject", withArguments: [
                    ["code": "NETWORK", "message": error.localizedDescription],
                ])
                return
            }
            let http = response as? HTTPURLResponse
            var headers: [String: String] = [:]
            http?.allHeaderFields.forEach { key, value in
                headers["\(key)"] = "\(value)"
            }
            let bodyText = String(data: data ?? Data(), encoding: .utf8) ?? ""
            let result: [String: Any] = [
                "status": http?.statusCode ?? 0,
                "statusText": "",
                "headers": headers,
                "bodyText": bodyText,
                "finalUrl": http?.url?.absoluteString ?? url,
                "redirected": (http?.url?.absoluteString ?? url) != url,
            ]
            promise.invokeMethod("resolve", withArguments: [result])
        }
        task.resume()
    }

    private func installTimers() {
        context.globalObject.setObject({ [weak self] (fn: Any, ms: Any) in
            guard let self = self else { return 0 }
            self.nextTimerID += 1
            let id = self.nextTimerID
            let interval = max(0.0, (ms as? Double ?? 0.0) / 1000.0)
            let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { _ in
                (fn as? JSValue)?.call(withArguments: [])
                self.timers.removeValue(forKey: id)
            }
            self.timers[id] = timer
            return id
        }, forKeyedSubscript: "setTimeout")
        context.globalObject.setObject({ [weak self] (id: Any) in
            if let i = id as? Int { self?.timers[i]?.invalidate(); self?.timers.removeValue(forKey: i) }
        }, forKeyedSubscript: "clearTimeout")
    }

    private func readAssetString(_ name: String) -> String? {
        guard !name.contains("..") else { return nil }
        return try? String(contentsOfFile: bundledPath(name), encoding: .utf8)
    }

    private func bundledPath(_ name: String) -> String {
        let base = Bundle.main.bundleURL.appendingPathComponent(name).path
        if FileManager.default.fileExists(atPath: base) { return base }
        // Xcode flattens bundle resources: also probe by file name.
        let leaf = (name as NSString).lastPathComponent
        return Bundle.main.path(forResource: (leaf as NSString).deletingPathExtension,
                                ofType: (leaf as NSString).pathExtension) ?? base
    }

    /** RFC 8259 string quoting without relying on JSValue.toJSON. */
    private func jsonQuoted(_ s: String) -> String {
        var out = "\""
        for scalar in s.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
        return out
    }
}

/** JSON-file backed persistent store (atomic writes, BINARY key order). */
final class AltFileStorage {
    private let file: URL
    private var map: [String: String]
    private let lock = NSLock()

    init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appendingPathComponent("storage.json")
        if let data = try? Data(contentsOf: file),
           let decoded = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
            map = decoded
        } else {
            map = [:]
        }
    }

    func get(_ key: String) -> String? { lock.lock(); defer { lock.unlock() }; return map[key] }

    func set(_ key: String, _ value: String) {
        lock.lock(); defer { lock.unlock() }
        map[key] = value
        persistLocked()
    }

    func delete(_ key: String) {
        lock.lock(); defer { lock.unlock() }
        map.removeValue(forKey: key)
        persistLocked()
    }

    func keys(_ prefix: String) -> [String] {
        lock.lock(); defer { lock.unlock() }
        return map.keys.filter { $0.hasPrefix(prefix) }.sorted()
    }

    private func persistLocked() {
        if let data = try? JSONSerialization.data(withJSONObject: map, options: [.sortedKeys]) {
            try? data.write(to: file, options: [.atomic])
        }
    }
}
