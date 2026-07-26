// swift-tools-version:5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.
// Swift 5 language mode is used to avoid Swift 6 strict-concurrency errors.

import PackageDescription

let package = Package(
    name: "MeetingRecorder",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        // Menu-bar-only agent app. No external dependencies — only system frameworks
        // (SwiftUI, AppKit, AVFoundation, UserNotifications, Security, Carbon, Foundation).
        // Info.plist and helper scripts live outside the target.
        .executableTarget(
            name: "MeetingRecorder",
            path: "Sources/MeetingRecorder"
        )
    ]
)
