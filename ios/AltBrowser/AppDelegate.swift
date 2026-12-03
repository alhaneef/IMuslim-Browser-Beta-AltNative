/**
 * AppDelegate.swift — AltNative iOS shell entry.
 *
 * BismiLLAH Ar-Rahman Ar-Raheem.
 *
 * Boot order: integrity gate (AltIntegrityGate, honest failure screen on any
 * mismatch) -> AltEngineHost (JavaScriptCore, real bundles, real birrHost
 * surface) -> AltApp.mount -> real UIKit views from patches. NO WebView
 * anywhere in this application.
 */

import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private var host: AltEngineHost?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil,
    ) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        self.window = window

        if let failure = AltIntegrityGate.verify(bundle: Bundle.main) {
            window.rootViewController = FailureViewController(message: failure)
            window.makeKeyAndVisible()
            return true
        }

        let container = UIView()
        container.backgroundColor = .systemBackground
        let rootVC = UIViewController()
        rootVC.view = container
        window.rootViewController = rootVC
        window.makeKeyAndVisible()

        let engineHost = AltEngineHost(container: container)
        self.host = engineHost
        engineHost.boot { [weak self] error in
            if let error = error {
                self?.window?.rootViewController = FailureViewController(message: error)
            }
        }
        return true
    }
}

/** Honest failure screen (native views only, no mock fallback). */
final class FailureViewController: UIViewController {
    private let message: String

    init(message: String) {
        self.message = message
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.12, green: 0.36, blue: 0.27, alpha: 1.0)
        let title = UILabel()
        title.text = "Integrity check failed"
        title.font = .boldSystemFont(ofSize: 20)
        title.textColor = UIColor(red: 0.96, green: 0.94, blue: 0.90, alpha: 1.0)
        let body = UITextView()
        body.text = "This build of IMuslim Browser Alt Edition will not start.\n\n" + message
        body.font = .systemFont(ofSize: 15)
        body.textColor = UIColor(red: 0.91, green: 0.89, blue: 0.83, alpha: 1.0)
        body.backgroundColor = .clear
        body.isEditable = false
        view.addSubview(title)
        view.addSubview(body)
        title.translatesAutoresizingMaskIntoConstraints = false
        body.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
            title.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            title.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            body.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 16),
            body.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            body.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            body.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
        ])
    }
}
