// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "OpenRemote",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "RemoteKit", targets: ["RemoteKit"]),
        .executable(name: "OpenRemote", targets: ["OpenRemote"]),
        .executable(name: "remote-listen", targets: ["remote-listen"]),
    ],
    targets: [
        // 可复用模块：按键监听、按键拦截、电量、对外事件。不依赖 AppKit。
        .target(name: "RemoteKit", linkerSettings: [.linkedFramework("IOKit")]),
        // 菜单栏 App。
        .executableTarget(name: "OpenRemote", dependencies: ["RemoteKit"], linkerSettings: [.linkedFramework("AppKit")]),
        // 最小订阅示例：另一个进程接收"开始说话/结束说话"。
        .executableTarget(name: "remote-listen", dependencies: ["RemoteKit"]),
    ]
)
