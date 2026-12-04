import SwiftUI

public struct PlatformSourceBadge: View {
    public let source: PlaylistSource
    public var size: CGFloat = 22

    public init(source: PlaylistSource, size: CGFloat = 22) {
        self.source = source
        self.size = size
    }

    public init(platform: MediaPlatform, size: CGFloat = 22) {
        self.source = PlaylistSourceResolver.fromPlatform(platform)
        self.size = size
    }

    public var body: some View {
        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 24.0
            context.scaleBy(x: s, y: s)

            switch source {
            case .youtube:
                drawYouTube(in: &context)
            case .spotify:
                drawSpotify(in: &context)
            case .tiktok:
                drawTikTok(in: &context)
            case .dailymotion:
                drawDailymotion(in: &context)
            case .facebook:
                drawFacebook(in: &context)
            case .local:
                drawLocal(in: &context)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(accessibilityTitle)
    }

    private var accessibilityTitle: String {
        switch source {
        case .youtube: return "YouTube"
        case .spotify: return "Spotify"
        case .tiktok: return "TikTok"
        case .dailymotion: return "Dailymotion"
        case .facebook: return "Facebook"
        case .local: return "Local Audio"
        }
    }

    // Matches Android ic_source_youtube.xml
    private func drawYouTube(in context: inout GraphicsContext) {
        let bg = Path(roundedRect: CGRect(x: 2, y: 5, width: 20, height: 14), cornerRadius: 4.2)
        context.fill(bg, with: .color(Color(hex: "#FF0000")))

        var play = Path()
        play.move(to: CGPoint(x: 10, y: 9))
        play.addLine(to: CGPoint(x: 15.2, y: 12))
        play.addLine(to: CGPoint(x: 10, y: 15))
        play.closeSubpath()
        context.fill(play, with: .color(.white))
    }

    // Matches Android ic_source_spotify.xml
    private func drawSpotify(in context: inout GraphicsContext) {
        let circle = Path(ellipseIn: CGRect(x: 2, y: 2, width: 20, height: 20))
        context.fill(circle, with: .color(Color(hex: "#1DB954")))

        var arc1 = Path()
        arc1.move(to: CGPoint(x: 6.8, y: 9.2))
        arc1.addQuadCurve(to: CGPoint(x: 17.5, y: 10.1), control: CGPoint(x: 12.2, y: 7.8))
        context.stroke(arc1, with: .color(.white), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))

        var arc2 = Path()
        arc2.move(to: CGPoint(x: 7.6, y: 12.3))
        arc2.addQuadCurve(to: CGPoint(x: 16.4, y: 13.1), control: CGPoint(x: 12.0, y: 11.1))
        context.stroke(arc2, with: .color(.white), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))

        var arc3 = Path()
        arc3.move(to: CGPoint(x: 8.5, y: 15.2))
        arc3.addQuadCurve(to: CGPoint(x: 15.2, y: 15.9), control: CGPoint(x: 11.9, y: 14.3))
        context.stroke(arc3, with: .color(.white), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
    }

    // Matches Android ic_source_tiktok.xml
    private func drawTikTok(in context: inout GraphicsContext) {
        let circle = Path(ellipseIn: CGRect(x: 2, y: 2, width: 20, height: 20))
        context.fill(circle, with: .color(Color(hex: "#111827")))

        context.fill(tikTokNotePath(offsetX: -0.4, offsetY: -0.35), with: .color(Color(hex: "#25F4EE")))
        context.fill(tikTokNotePath(offsetX: 0.4, offsetY: 0.35), with: .color(Color(hex: "#FE2C55")))
        context.fill(tikTokNotePath(offsetX: 0, offsetY: 0), with: .color(.white))
    }

    private func tikTokNotePath(offsetX: CGFloat, offsetY: CGFloat) -> Path {
        var path = Path()
        let stem = CGRect(x: 12.8 + offsetX, y: 6.75 + offsetY, width: 1.5, height: 7.4)
        path.addRect(stem)

        let head = CGRect(x: 8.4 + offsetX, y: 12.2 + offsetY, width: 5.5, height: 5.0)
        path.addEllipse(in: head)

        var flag = Path()
        flag.move(to: CGPoint(x: 13.8 + offsetX, y: 6.75 + offsetY))
        flag.addQuadCurve(
            to: CGPoint(x: 16.5 + offsetX, y: 9.2 + offsetY),
            control: CGPoint(x: 14.5 + offsetX, y: 8.8 + offsetY)
        )
        flag.addLine(to: CGPoint(x: 16.5 + offsetX, y: 10.6 + offsetY))
        flag.addQuadCurve(
            to: CGPoint(x: 13.8 + offsetX, y: 8.9 + offsetY),
            control: CGPoint(x: 14.8 + offsetX, y: 10.1 + offsetY)
        )
        flag.closeSubpath()
        path.addPath(flag)

        return path
    }

    // Matches Android ic_source_dailymotion.xml
    private func drawDailymotion(in context: inout GraphicsContext) {
        let circle = Path(ellipseIn: CGRect(x: 2, y: 2, width: 20, height: 20))
        context.fill(circle, with: .color(Color(hex: "#0066DC")))

        let stem = Path(roundedRect: CGRect(x: 13.5, y: 6.5, width: 2.2, height: 11), cornerRadius: 0.5)
        context.fill(stem, with: .color(.white))

        let bowlOuter = Path(ellipseIn: CGRect(x: 7.9, y: 9.6, width: 7.5, height: 8.0))
        context.fill(bowlOuter, with: .color(.white))

        let bowlInner = Path(ellipseIn: CGRect(x: 9.75, y: 11.4, width: 3.85, height: 4.4))
        context.fill(bowlInner, with: .color(Color(hex: "#0066DC")))
    }

    // Matches Android ic_source_facebook.xml
    private func drawFacebook(in context: inout GraphicsContext) {
        let circle = Path(ellipseIn: CGRect(x: 2, y: 2, width: 20, height: 20))
        context.fill(circle, with: .color(Color(hex: "#1877F2")))

        var f = Path()
        f.move(to: CGPoint(x: 13.3, y: 21.8))
        f.addLine(to: CGPoint(x: 13.3, y: 14.8))
        f.addLine(to: CGPoint(x: 15.65, y: 14.8))
        f.addLine(to: CGPoint(x: 16.05, y: 11.95))
        f.addLine(to: CGPoint(x: 13.3, y: 11.95))
        f.addLine(to: CGPoint(x: 13.3, y: 10.15))
        f.addQuadCurve(to: CGPoint(x: 14.8, y: 8.65), control: CGPoint(x: 13.3, y: 8.8))
        f.addLine(to: CGPoint(x: 16.2, y: 8.65))
        f.addLine(to: CGPoint(x: 16.2, y: 6.2))
        f.addQuadCurve(to: CGPoint(x: 13.9, y: 5.95), control: CGPoint(x: 15.0, y: 5.95))
        f.addQuadCurve(to: CGPoint(x: 10.75, y: 9.8), control: CGPoint(x: 10.75, y: 6.1))
        f.addLine(to: CGPoint(x: 10.75, y: 11.95))
        f.addLine(to: CGPoint(x: 8.2, y: 11.95))
        f.addLine(to: CGPoint(x: 8.2, y: 14.8))
        f.addLine(to: CGPoint(x: 10.75, y: 14.8))
        f.addLine(to: CGPoint(x: 10.75, y: 21.8))
        f.closeSubpath()
        context.fill(f, with: .color(.white))
    }

    // Matches Android ic_source_local.xml
    private func drawLocal(in context: inout GraphicsContext) {
        let circle = Path(ellipseIn: CGRect(x: 2, y: 2, width: 20, height: 20))
        context.fill(circle, with: .color(Color(hex: "#64748B")))

        let stem = Path(roundedRect: CGRect(x: 12.5, y: 7.0, width: 1.6, height: 8.4), cornerRadius: 0.4)
        context.fill(stem, with: .color(.white))

        let flag = Path(roundedRect: CGRect(x: 12.5, y: 7.0, width: 4.0, height: 2.4), cornerRadius: 0.6)
        context.fill(flag, with: .color(.white))

        let noteHead = Path(ellipseIn: CGRect(x: 8.5, y: 13.0, width: 5.5, height: 4.8))
        context.fill(noteHead, with: .color(.white))
    }
}
