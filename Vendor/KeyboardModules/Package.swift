// swift-tools-version: 6.2
// iikb(https://github.com/AVGVSTVS96/iikb, MIT, commit 36c225d)의 키보드 엔진 중 키보드 확장에 필요한 셋만 옮겨 왔다.
// 원본의 KeyboardModules/Package.swift 에서 Store·FullKeyboard·Voice·도구·테스트를 뺐다. 소스는 손대지 않는다 —
// 한국어는 따로 모듈을 만들어 얹는다. 업스트림을 다시 가져올 때 이 셋을 통째로 덮어쓰면 된다.
import PackageDescription

let shipped: [SwiftSetting] = []
let onMain: [SwiftSetting] = shipped + [.defaultIsolation(MainActor.self)]

let package = Package(
    name: "KeyboardModules",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "KeyboardCore", targets: ["KeyboardCore"]),
        .library(name: "KeyboardEnglish", targets: ["KeyboardEnglish"]),
        .library(name: "KeyboardUI", targets: ["KeyboardUI"]),
    ],
    targets: [
        .target(name: "KeyboardCore", exclude: ["AGENTS.md"], swiftSettings: shipped),
        .target(
            name: "KeyboardEnglish", dependencies: ["KeyboardCore"],
            exclude: ["AGENTS.md", "Resources/LEXICON-LICENSE", "Resources/NETWORK-LICENSE"],
            resources: [
                .copy("Resources/en.lexicon"), .copy("Resources/en.network"), .copy("Resources/en.swipe"),
                .copy("Resources/SWIPE-LICENSE"), .copy("Resources/emoji.txt"), .copy("Resources/emoji-search.txt"),
            ], swiftSettings: shipped),
        .target(
            name: "KeyboardUI", dependencies: ["KeyboardCore", "KeyboardEnglish"], exclude: ["AGENTS.md"],
            swiftSettings: onMain),
    ]
)
