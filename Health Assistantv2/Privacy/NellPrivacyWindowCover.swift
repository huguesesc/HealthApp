import SwiftUI
import UIKit

/// A scene-owned cover above app sheets and navigation presentations, without
/// replacing the main key window. The root modifier remains a fallback until
/// the scene is attached. Native OS alerts and system keyboard behavior still
/// require physical-device testing.
struct NellPrivacyWindowCover: UIViewRepresentable {
    let visible: Bool
    let content: AnyView

    final class Anchor: UIView {
        var attached: ((UIWindow?) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            attached?(window)
        }
    }

    @MainActor
    final class Coordinator {
        weak var source: UIWindow?
        private var cover: UIWindow?
        private var host: UIHostingController<AnyView>?
        private var priorAccessibilityHidden: Bool?
        private var visible = false
        private var content = AnyView(Color.clear)

        func configure(visible: Bool, content: AnyView, source: UIWindow?) {
            self.visible = visible
            self.content = content
            attach(source)
        }

        func attach(_ source: UIWindow?) {
            if self.source !== source {
                hide()
                cover = nil
                host = nil
                self.source = source
            }
            refresh()
        }

        private func refresh() {
            guard visible, let source, let scene = source.windowScene else {
                hide()
                return
            }
            if cover == nil {
                let controller = UIHostingController(rootView: content)
                controller.view.backgroundColor = .systemBackground
                controller.view.accessibilityViewIsModal = true
                let window = UIWindow(windowScene: scene)
                window.windowLevel = UIWindow.Level.alert + 1
                window.rootViewController = controller
                window.backgroundColor = .systemBackground
                cover = window
                host = controller
            }
            host?.rootView = content
            if priorAccessibilityHidden == nil {
                priorAccessibilityHidden = source.accessibilityElementsHidden
                source.accessibilityElementsHidden = true
                source.endEditing(true)
            }
            cover?.isHidden = false
        }

        func hide() {
            cover?.isHidden = true
            if let priorAccessibilityHidden {
                source?.accessibilityElementsHidden = priorAccessibilityHidden
            }
            priorAccessibilityHidden = nil
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> Anchor {
        let view = Anchor(frame: .zero)
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.attached = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(window)
        }
        return view
    }

    func updateUIView(_ uiView: Anchor, context: Context) {
        context.coordinator.configure(visible: visible, content: content, source: uiView.window)
    }

    static func dismantleUIView(_ uiView: Anchor, coordinator: Coordinator) {
        uiView.attached = nil
        coordinator.attach(nil)
    }
}
