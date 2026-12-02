load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# rules_apple compiles the optional image classifier into the main app's .mlmodelc resource.
filegroup(
    name = "CoreMLClassifier",
    srcs = glob(["Models/NagramNSFWClassifierV1.mlmodel"], allow_empty = True),
    visibility = ["//Telegram:__pkg__"],
)

swift_library(
    name = "NagramSensitiveMedia",
    module_name = "NagramSensitiveMedia",
    srcs = glob(["Sources/**/*.swift"]),
    # The toolchain appends a driver-level warning override for upstream modules.
    copts = ["-Xfrontend", "-warnings-as-errors"],
    linkopts = ["-weak_framework", "SensitiveContentAnalysis"],
    deps = [
        "//Nagram/Settings:NagramSettings",
        "//Nagram/SettingsSignal:NagramSettingsSignal",
        "//Nagram/Strings:NagramStrings",
        "//submodules/AccountContext:AccountContext",
        "//submodules/DirectMediaImageCache:DirectMediaImageCache",
        "//submodules/Display:Display",
        "//submodules/InvisibleInkDustNode:InvisibleInkDustNode",
        "//submodules/PhotoResources:PhotoResources",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/TinyThumbnail:TinyThumbnail",
    ],
    visibility = ["//visibility:public"],
)

swift_test(
    name = "SensitiveMediaLogicTests",
    srcs = [
        "Sources/NagramAnalysisScheduling.swift",
        "Sources/NagramCoreMLVerdict.swift",
        "Sources/NagramIncompleteVideoScans.swift",
        "Tests/SensitiveMediaLogicTests.swift",
    ],
)
