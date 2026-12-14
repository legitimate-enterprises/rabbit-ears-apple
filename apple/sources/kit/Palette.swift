/// The canvas colors every app's Theme names, as 0xRRGGBB for `Color(hex:)`.
public enum Palette {
    public static let ground: UInt32 = 0x1C1C1E
    public static let raised: UInt32 = 0x2A2A2D
    public static let card: UInt32 = 0x232326
    public static let amber: UInt32 = 0xF2B33D
    public static let green: UInt32 = 0x5BD47A
    /// Errors, and a server reached over plain http.
    public static let red: UInt32 = 0xFF6B6B
    public static let light: UInt32 = 0xF2F2F7
    public static let secondary: UInt32 = 0x98989D
    public static let synopsis: UInt32 = 0xC7C7CC
    /// The line under Home's hero title.
    public static let heroLine: UInt32 = 0xD5D8E6
    /// A chapter's mark on a scrub bar.
    public static let chapterMark: UInt32 = 0x0B0F14
    /// A scrub preview's placeholder, top to bottom; tvOS draws the first two.
    public static let preview: [UInt32] = [0x2E6B8A, 0x17304A, 0x0E1C2C]
}
