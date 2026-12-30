#if targetEnvironment(macCatalyst)
import SwiftUI
import UIKit

struct MacWindowConfigurator: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        private let minimumSize = CGSize(width: 960, height: 640)

        override func loadView() {
            let view = UIView(frame: .zero)
            view.isUserInteractionEnabled = false
            self.view = view
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            configureWindow()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            configureWindow()
        }

        private func configureWindow() {
            guard let scene = view.window?.windowScene, let restrictions = scene.sizeRestrictions else { return }
            if restrictions.minimumSize != minimumSize {
                restrictions.minimumSize = minimumSize
            }
        }
    }
}
#endif
