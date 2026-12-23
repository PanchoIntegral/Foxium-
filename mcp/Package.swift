// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FoxiumMCP",
    platforms: [.macOS(.v15)],
    dependencies: [.package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "1.0.0")],
    targets: [.executableTarget(name: "FoxiumMCP", dependencies: [.product(name: "MCP", package: "swift-sdk")])]
)
