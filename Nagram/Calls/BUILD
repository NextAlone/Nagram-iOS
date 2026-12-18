load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "NagramCalls",
    module_name = "NagramCalls",
    srcs = glob(["Sources/**/*.swift"]),
    copts = ["-warnings-as-errors"],
    deps = [
        "//submodules/TelegramCore:TelegramCore",
    ],
    visibility = ["//visibility:public"],
)

swift_test(
    name = "NagramCallsTests",
    srcs = [
        "Sources/GroupCallLocalVolumeStore.swift",
        "Tests/GroupCallLocalVolumeStoreTests.swift",
    ],
)
