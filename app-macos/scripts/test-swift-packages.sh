# Source this after defining APP_DIR and TEST_DIR.
# Reuse the app's locked package versions and compiled test dependencies.
. "$APP_DIR/scripts/test-swift.sh"
BUILD_DIR=${SNAPO_DERIVED_DATA:-"$APP_DIR/.build/tests"}
CONFIGURATION=${SNAPO_TEST_CONFIGURATION:-Local}
if [ -z "${SNAPO_DERIVED_DATA:-}" ]; then
  xcodebuild -quiet -project "$APP_DIR/Snap-O.xcodeproj" -scheme Snap-OIntegrationTests \
    -configuration "$CONFIGURATION" -derivedDataPath "$BUILD_DIR" \
    -onlyUsePackageVersionsFromResolvedFile -skipPackageUpdates \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build-for-testing
fi
PRODUCTS="$BUILD_DIR/Build/Products/$CONFIGURATION"
export LLVM_PROFILE_FILE="$TEST_DIR/%m.profraw"

# Xcode shares these frameworks between the application and its test bundle.
# Link the same copies so dependency overrides reach the code under test.
swiftc_with_test_dependencies() {
  for framework in "$PRODUCTS/PackageFrameworks/"*.framework; do
    case "$framework" in
      *TestSupport.framework) continue ;;
    esac
    set -- "$@" -framework "$(basename "$framework" .framework)"
  done
  swiftc_for_tests -profile-generate -I "$PRODUCTS" \
    -F "$PRODUCTS/PackageFrameworks" \
    -Xlinker -rpath -Xlinker "$PRODUCTS/PackageFrameworks" "$@"
}

swiftc_with_static_packages() {
  for modulemap in "$BUILD_DIR/Build/Intermediates.noindex/GeneratedModuleMaps/"*.modulemap \
    "$BUILD_DIR/SourcePackages/checkouts/"*/Sources/*/include/module.modulemap; do
    set -- "$@" -Xcc "-fmodule-map-file=$modulemap"
  done

  # Shared frameworks supply these modules. Callers link test support explicitly.
  for object in "$PRODUCTS/"*.o; do
    case "${object##*/}" in
      Dependencies.o|Clocks.o|CombineSchedulers.o|ConcurrencyExtras.o|IssueReporting.o|*TestSupport.o) continue ;;
    esac
    set -- "$@" "$object"
  done
  swiftc_with_test_dependencies "$@"
}
