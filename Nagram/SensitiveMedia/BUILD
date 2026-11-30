load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "NagramSensitiveMedia",
    module_name = "NagramSensitiveMedia",
    srcs = glob(["Sources/**/*.swift"]),
    copts = ["-warnings-as-errors"],
    linkopts = ["-weak_framework", "SensitiveContentAnalysis"],
    deps = [
        "//Nagram/SettingsSignal:NagramSettingsSignal",
        "//Nagram/Strings:NagramStrings",
        "//submodules/AccountContext:AccountContext",
        "//submodules/DirectMediaImageCache:DirectMediaImageCache",
        "//submodules/InvisibleInkDustNode:InvisibleInkDustNode",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/TinyThumbnail:TinyThumbnail",
    ],
    visibility = ["//visibility:public"],
)
