/**
 * AltApplier.swift — AltNative iOS patch-protocol applier.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * Applies the JSON NativeDOM patch protocol (ops setRoot / setProps /
 * replace / insert / remove / move over ViewNode {type, props, children})
 * to REAL UIKit views. There is NO WebView anywhere: labels, text fields,
 * buttons, stacks, scroll views. Paths address CHILDREN, exactly like the
 * Android applier and the BirrStack executable spec.
 */

import UIKit

final class AltApplier {
    private let container: UIView
    private var root: UIView?
    private let queue = DispatchQueue.main

    /// target -> { press: [listener], change: [listener] } — wired when testID present.
    var onUIEvent: ((String, String, String?) -> Void)?

    init(container: UIView) {
        self.container = container
    }

    /// Apply a patch array (JSON string) on the main thread.
    func applyPatches(_ json: String) {
        queue.async { [weak self] in
            guard let self = self else { return }
            do {
                guard let arr = try AltJSON.array(json) as? [[String: Any]] else { return }
                for patch in arr { self.apply(patch) }
            } catch {
                NSLog("[AltApplier] patch error: \(error)")
            }
        }
    }

    private func apply(_ patch: [String: Any]) {
        switch patch["op"] as? String {
        case "setRoot":
            container.subviews.forEach { $0.removeFromSuperview() }
            if let node = patch["node"] as? [String: Any] {
                let view = materialize(node)
                container.addSubview(view)
                view.translatesAutoresizingMaskIntoConstraints = false
                NSLayoutConstraint.activate([
                    view.topAnchor.constraint(equalTo: container.topAnchor),
                    view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                    view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                    view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                ])
                root = view
            }
        case "setProps":
            if let path = patch["path"] as? [Int], let view = nodeAt(path),
               let props = patch["props"] as? [String: Any] {
                applyProps(view, props)
            }
        case "replace":
            replace(at: patch["path"] as? [Int], with: patch["node"] as? [String: Any])
        case "insert":
            insert(at: patch["path"] as? [Int], node: patch["node"] as? [String: Any])
        case "remove":
            if let path = patch["path"] as? [Int], let parent = parentOf(path) {
                let idx = path.last!
                if idx >= 0 && idx < parent.subviews.count {
                    parent.subviews[idx].removeFromSuperview()
                }
            }
        case "move":
            if let path = patch["path"] as? [Int], let parent = nodeAt(path) {
                let from = patch["from"] as? Int ?? 0
                let to = patch["to"] as? Int ?? 0
                if from < parent.subviews.count {
                    let child = parent.subviews[from]
                    child.removeFromSuperview()
                    let dest = min(to, parent.subviews.count)
                    parent.insertSubview(child, at: dest)
                }
            }
        default:
            NSLog("[AltApplier] unknown op \(patch["op"] ?? "?")")
        }
    }

    // ---------------- materialization ----------------

    private func materialize(_ node: [String: Any]) -> UIView {
        let type = node["type"] as? String ?? "view"
        let props = node["props"] as? [String: Any] ?? [:]
        let children = node["children"] as? [[String: Any]] ?? []

        let view: UIView
        switch type {
        case "text":
            let l = UILabel()
            l.numberOfLines = 0
            view = l
        case "button":
            view = UIButton(type: .system)
        case "input":
            let f = UITextField()
            f.borderStyle = .roundedRect
            f.autocorrectionType = .no
            view = f
        case "scroll":
            view = UIScrollView()
        case "list", "view":
            let s = UIStackView()
            s.axis = (props["direction"] as? String == "row") ? .horizontal : .vertical
            s.spacing = 4
            view = s
        default:
            let s = UIStackView()
            s.axis = .vertical
            view = s
        }
        applyProps(view, props)
        for child in children {
            let childView = materialize(child)
            (view as? UIStackView)?.addArrangedSubview(childView)
            if view is UIStackView {
                // stacks need pinning; keep wrap/fit natural
                childView.translatesAutoresizingMaskIntoConstraints = false
            } else if let scroll = view as? UIScrollView {
                scroll.addSubview(childView)
            } else {
                view.addSubview(childView)
            }
        }
        // basic stack-child expansion via intrinsic sizes; a full constraint
        // engine is intentionally out of scope for the alpha applier.
        return view
    }

    // ---------------- props ----------------

    private func dp(_ v: CGFloat) -> CGFloat { v }

    private func color(_ hex: String) -> UIColor? {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8 else { return nil }
        var value: UInt64 = 0
        Scanner(string: s).scanHexInt64(&value)
        if s.count == 8 { value = (value >> 8) & 0xFFFFFF }
        return UIColor(red: CGFloat((value >> 16) & 0xFF) / 255.0,
                       green: CGFloat((value >> 8) & 0xFF) / 255.0,
                       blue: CGFloat(value & 0xFF) / 255.0,
                       alpha: 1.0)
    }

    private func applyProps(_ view: UIView, _ props: [String: Any]) {
        if let bg = props["background"] as? String, let c = color(bg) {
            view.backgroundColor = c
        }
        if let corner = props["cornerRadius"] as? Double {
            view.layer.cornerRadius = CGFloat(corner)
            view.layer.masksToBounds = true
        }
        if let pad = props["padding"] as? Double {
            if let scroll = view as? UIScrollView {
                scroll.contentInset = UIEdgeInsets(top: pad, left: pad, bottom: pad, right: pad)
            } else {
                view.layoutMargins = UIEdgeInsets(top: pad, left: pad, bottom: pad, right: pad)
            }
        }
        if let text = props["text"] as? String {
            if let l = view as? UILabel { l.text = text }
            if let b = view as? UIButton { b.setTitle(text, for: .normal) }
        }
        if let hint = props["placeholder"] as? String, let f = view as? UITextField {
            f.placeholder = hint
        }
        if let fontSize = props["fontSize"] as? Double {
            if let l = view as? UILabel { l.font = .systemFont(ofSize: fontSize) }
            if let b = view as? UIButton { b.titleLabel?.font = .systemFont(ofSize: fontSize) }
        }
        if let fg = props["color"] as? String, let c = color(fg) {
            if let l = view as? UILabel { l.textColor = c }
            if let b = view as? UIButton { b.setTitleColor(c, for: .normal) }
            if let f = view as? UITextField { f.textColor = c }
        }
        if let align = props["textAlign"] as? String, let l = view as? UILabel {
            switch align {
            case "center": l.textAlignment = .center
            case "end": l.textAlignment = .right
            default: l.textAlignment = .natural
            }
        }
        if let testID = props["testID"] as? String, !testID.isEmpty {
            view.accessibilityIdentifier = testID
            wireEvents(view, testID)
        }
    }

    // ---------------- path addressing ----------------

    private func nodeAt(_ path: [Int]) -> UIView? {
        guard let r = root else { return nil }
        if path.isEmpty { return r }
        var node: UIView = r
        for idx in path {
            guard let parent = node.subviews.count > idx ? node : nil, idx >= 0,
                  idx < parent.subviews.count else { return nil }
            node = parent.subviews[idx]
        }
        return node
    }

    private func parentOf(_ childPath: [Int]) -> UIView? {
        guard childPath.count > 0 else { return nil }
        return nodeAt(Array(childPath.dropLast()))
    }

    private func insert(at path: [Int]?, node: [String: Any]?) {
        guard let path = path, let node = node, path.count > 0,
              let parent = parentOf(path) else { return }
        let idx = min(path.last!, parent.subviews.count)
        let fresh = materialize(node)
        parent.addSubview(fresh)
        if let stack = parent as? UIStackView {
            stack.insertArrangedSubview(fresh, at: idx)
        }
        applyProps(fresh, node["props"] as? [String: Any] ?? [:])
    }

    private func replace(at path: [Int]?, with node: [String: Any]?) {
        guard let path = path, let node = node, path.count > 0,
              let parent = parentOf(path) else { return }
        let idx = path.last!
        guard idx < parent.subviews.count else { return }
        let old = parent.subviews[idx]
        let fresh = materialize(node)
        parent.insertSubview(fresh, aboveSubview: old)
        fresh.frame = old.frame
        old.removeFromSuperview()
        if let stack = parent as? UIStackView {
            stack.removeArrangedSubview(old)
            stack.insertArrangedSubview(fresh, at: min(idx, stack.arrangedSubviews.count))
        }
    }

    // ---------------- events ----------------

    private var wired: Set<String> = []

    private func wireEvents(_ view: UIView, _ testID: String) {
        guard !wired.contains(testID) else { return }
        wired.insert(testID)
        if let b = view as? UIButton {
            b.addTarget(self, action: #selector(pressed(_:)), for: .touchUpInside)
        }
        if let f = view as? UITextField {
            f.addTarget(self, action: #selector(textChanged(_:)), for: .editingChanged)
            f.addTarget(self, action: #selector(submitted(_:)), for: .editingDidEndOnExit)
        }
    }

    @objc private func pressed(_ sender: UIButton) {
        onUIEvent?(sender.accessibilityIdentifier ?? "", "press", nil)
    }

    @objc private func textChanged(_ sender: UITextField) {
        onUIEvent?(sender.accessibilityIdentifier ?? "", "change", sender.text)
    }

    @objc private func submitted(_ sender: UITextField) {
        onUIEvent?(sender.accessibilityIdentifier ?? "", "submit", sender.text)
    }
}

/** Minimal JSON helpers (JSONSerialization wrappers, injection-safe). */
enum AltJSON {
    static func array(_ s: String) throws -> Any {
        guard let data = s.data(using: .utf8) else { return [:] }
        return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }
}
