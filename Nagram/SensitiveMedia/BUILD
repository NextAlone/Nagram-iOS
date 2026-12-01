load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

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
