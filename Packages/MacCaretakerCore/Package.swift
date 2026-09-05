// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "MacCaretakerCore", platforms: [.macOS(.v14)], products: [.library(name: "MacCaretakerCore", targets: ["MacCaretakerCore"])], targets: [.target(name: "MacCaretakerCore"), .testTarget(name: "MacCaretakerCoreTests", dependencies: ["MacCaretakerCore"])])
