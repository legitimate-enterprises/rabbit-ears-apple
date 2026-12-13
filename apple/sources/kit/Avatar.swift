import SwiftUI

/// A person's picture: their initial on their color until the Gravatar arrives, which then fades in over it.
/// Size is its only parameter; every client draws every avatar with this.
public struct Avatar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let face: PersonFace
    let size: CGFloat
    @State private var image: PlatformImage?

    public init(face: PersonFace, size: CGFloat) { (self.face, self.size) = (face, size) }

    public init(account: Account, size: CGFloat) { self.init(face: PersonFace(account), size: size) }

    public var body: some View {
        AvatarArt(face: face, size: size, image: image)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: image != nil)
            .task(id: "\(face.id)/\(face.avatarUrl ?? "")") {
                let bitmap = await model.artwork?.avatarImage(face, maxPixel: ArtImage.pixels(size, scale))
                image = bitmap.map(PlatformImage.from)
            }
    }
}

/// Avatar's drawing, for a caller that already holds the picture, as an iOS bar item does.
public struct AvatarArt: View {
    let face: PersonFace
    let size: CGFloat
    let image: PlatformImage?

    public init(face: PersonFace, size: CGFloat, image: PlatformImage?) {
        (self.face, self.size, self.image) = (face, size, image)
    }

    public var body: some View {
        Circle().fill(Color(hex: face.rgb)).frame(width: size, height: size)
            .overlay {
                Text(face.name.prefix(1).uppercased()).font(.system(size: size * 0.41, weight: .bold))
                    .foregroundStyle(.white)
            }
            .overlay { if let image { Image(platformImage: image).resizable().scaledToFill().transition(.opacity) } }
            .clipShape(.circle)
            .accessibilityHidden(true)
    }
}
