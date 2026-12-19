load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "TextInputMenu",
    module_name = "TextInputMenu",
    srcs = glob([
		"Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        # MARK: NAGRAM
        "//Nagram/Strings:NagramStrings",
    ],
    visibility = [
        "//visibility:public",
    ],
)
