# CLT 27.2 can ship the @State macro declaration without its SwiftUI plug-in.
# Respect explicit SDKs and use the installed macOS 26 SDK only on affected toolchains.
if [[ -z "${SDKROOT:-}" ]]; then
  pulsar_sdk="$(xcrun --sdk macosx --show-sdk-path)"
  pulsar_sdk="$(cd -P "$pulsar_sdk" && pwd)"
  pulsar_toolchain="$(dirname "$(xcrun --find swiftc)")/../lib/swift/host/plugins"
  if [[ "$pulsar_sdk" == */CommandLineTools/SDKs/MacOSX27* &&
        ! -e "$pulsar_toolchain/libSwiftUIMacros.dylib" &&
        -d "$(dirname "$pulsar_sdk")/MacOSX26.sdk" ]]; then
    export SDKROOT="$(dirname "$pulsar_sdk")/MacOSX26.sdk"
  fi
  unset pulsar_sdk pulsar_toolchain
fi
