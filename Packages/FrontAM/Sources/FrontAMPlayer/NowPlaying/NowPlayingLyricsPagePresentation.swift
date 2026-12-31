// Player presentation for the MeloX-derived components (GPL-3.0).
import SwiftUI

struct NowPlayingPagePresentation: ViewModifier {
    @Environment(\.nowPlayingLayout) private var layout
    let isVisible: Bool
    let page: NowPlayingPage
    var selectedPage: NowPlayingPage? = nil
    var change: NowPlayingPageChange? = nil
    var animates = true
    var clipsAboveControls = true
    var usesVerticalSlide = true

    static func scaleAnchor(top: CGFloat, height: CGFloat) -> UnitPoint {
        guard height > 0, height.isFinite, top.isFinite else { return .center }
        let fraction = top / height
        return fraction.isFinite ? UnitPoint(x: 0.5, y: fraction) : .center
    }

    func body(content: Content) -> some View {
        let selection = selectedPage ?? (isVisible ? page : .artwork)
        let hiddenScale: CGFloat = usesVerticalSlide
            ? (selection == .artwork && change == nil ? 0.95 : 0.9)
            : 0.97
        let spatialAnimation: Animation? = animates ? NowPlayingPageTransition.animation : nil
        let opacityAnimation: Animation? = if !animates {
            nil
        } else {
            isVisible ? .easeInOut(duration: 0.26) : .easeInOut(duration: 0.2)
        }
        GeometryReader { proxy in
            let topExtension = page == .queue ? NowPlayingSongHeader.lift : 0
            let anchor = usesVerticalSlide
                ? Self.scaleAnchor(top: layout.pageY(319.3) + topExtension, height: proxy.size.height)
                : .center
            let yOffset: CGFloat = (usesVerticalSlide && selection == .artwork) ? 470 * layout.verticalScale : 0
            Color.clear
                .frame(width: proxy.size.width,
                       height: clipsAboveControls ? layout.visiblePageHeight(proxy.size.height, topExtension: topExtension) : proxy.size.height)
                .overlay(alignment: .top) {
                    content
                        .scaleEffect(isVisible ? 1 : hiddenScale, anchor: anchor)
                        .offset(y: yOffset)
                        .animation(spatialAnimation, value: usesVerticalSlide ? selection : (isVisible ? page : .artwork))
                        .opacity(isVisible ? 1 : 0)
                        .animation(opacityAnimation, value: isVisible)
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
                .clipped()
        }
        .transaction { $0.animation = nil }
    }
}

struct NowPlayingPageChange {
    let id = UUID()
    let source: NowPlayingPage
    let destination: NowPlayingPage
    // Lyrics keep their artwork geometry when the queue cover is offscreen.
    let stationaryArtworkPage: NowPlayingPage?

    var matchesQueueAndArtwork: Bool {
        (source == .queue && destination == .artwork)
            || (source == .artwork && destination == .queue)
    }

    static let stationaryFade = Animation.easeInOut(duration: 0.18)

    static func resolveStationaryArtworkPage(
        from source: NowPlayingPage,
        to destination: NowPlayingPage,
        queueArtworkOffscreen: Bool
    ) -> NowPlayingPage? {
        queueArtworkOffscreen && NowPlayingPageTransition.isDirectLyricsQueueTransition(from: source, to: destination)
            ? .lyrics : nil
    }
}
