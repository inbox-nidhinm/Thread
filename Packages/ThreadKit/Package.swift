// swift-tools-version: 6.2
import PackageDescription

// The layers of Thread that do not need the app to exist, each its own module
// so the compiler holds every dependency to one direction: the model knows
// nothing, media reading knows the model, editing knows both, and nothing here
// knows about views except Theme, which is only tokens and drawing primitives.
let package = Package(
    name: "ThreadKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ThreadModel", targets: ["ThreadModel"]),
        .library(name: "ThreadMedia", targets: ["ThreadMedia"]),
        .library(name: "ThreadEditing", targets: ["ThreadEditing"]),
        .library(name: "ThreadPlayback", targets: ["ThreadPlayback"]),
        .library(name: "ThreadExport", targets: ["ThreadExport"]),
        .library(name: "ThreadAgent", targets: ["ThreadAgent"]),
        .library(name: "Theme", targets: ["Theme"]),
    ],
    dependencies: [
        .package(path: "../../Vendor/Twine/Packages/MotionSound"),
    ],
    targets: [
        // The project: plain Codable, Sendable value types. Foundation only.
        .target(name: "ThreadModel"),
        // Reading media files: their facts (length, size, rate, colour), their
        // fingerprints, and where a project keeps them.
        .target(name: "ThreadMedia", dependencies: ["ThreadModel"]),
        // Every allowed change as a command, and the store that applies them
        // with undo.
        .target(name: "ThreadEditing", dependencies: ["ThreadModel"]),
        // Decoded frames kept in memory for the viewer, read a second at a
        // time in the background.
        .target(name: "ThreadPlayback", dependencies: ["ThreadModel", .product(name: "MotionSound", package: "MotionSound")]),
        // The sequence written to a movie: picture and sound, SDR or HDR,
        // in the background, cancellable.
        .target(name: "ThreadExport", dependencies: ["ThreadModel", "ThreadPlayback"]),
        // The tools AI apps use (MCP), the protocol they speak, and the socket
        // and bridge their calls come through, one short connection a call.
        .target(name: "ThreadAgent", dependencies: ["ThreadModel", "ThreadEditing", "ThreadExport"]),
        // Tokens, type, grain and icons, copied from Twine for now.
        .target(name: "Theme", resources: [.copy("Resources/Textures"), .copy("Resources/Fonts")]),

        .testTarget(name: "ThreadModelTests", dependencies: ["ThreadModel"]),
        .testTarget(name: "ThreadMediaTests", dependencies: ["ThreadMedia"]),
        .testTarget(name: "ThreadEditingTests", dependencies: ["ThreadEditing"]),
        .testTarget(name: "ThreadPlaybackTests", dependencies: ["ThreadPlayback"]),
        .testTarget(name: "ThreadExportTests", dependencies: ["ThreadExport", "ThreadPlayback", "ThreadModel"]),
        .testTarget(name: "ThreadAgentTests", dependencies: ["ThreadAgent"]),
    ]
)
