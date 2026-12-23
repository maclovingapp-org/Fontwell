#!/usr/bin/env bash
# Build phase: Fontwell is Apple silicon only, but prebuilt frameworks (Sparkle) arrive universal. Strip every
# architecture we don't build from the embedded frameworks, then re-sign what changed, innermost code first.
set -euo pipefail

FRAMEWORKS="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
[ -d "$FRAMEWORKS" ] || { echo "error: $FRAMEWORKS is missing; the frameworks weren't embedded yet." >&2; exit 1; }

changed=false
while IFS= read -r -d '' file; do
  file -b "$file" | grep -q 'Mach-O universal' || continue
  for arch in $(lipo -archs "$file"); do
    [[ " $ARCHS " == *" $arch "* ]] || { lipo -remove "$arch" "$file" -output "$file"; changed=true; }
  done
done < <(find "$FRAMEWORKS" -type f -perm +111 -print0)

[ "$changed" = true ] || exit 0
[ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ] || { echo "warning: not signing, so thinned frameworks stay unsigned."; exit 0; }

sign() {
  # OTHER_CODE_SIGN_FLAGS carries --timestamp for releases.
  # shellcheck disable=SC2086
  codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" ${OTHER_CODE_SIGN_FLAGS:-} \
    --preserve-metadata=identifier,entitlements,flags,runtime "$1"
}
for framework in "$FRAMEWORKS"/*.framework; do
  # Deepest bundles first (XPC services, helper apps), then loose helper executables, then the framework.
  while IFS= read -r bundle; do sign "$bundle"; done < <(find "$framework/Versions" -mindepth 2 \
    \( -name '*.xpc' -o -name '*.app' \) -prune -print | awk '{ print length, $0 }' | sort -rn | cut -d' ' -f2-)
  for version in "$framework"/Versions/*; do
    [ -L "$version" ] && continue
    for helper in "$version"/*; do
      [ -f "$helper" ] && [ -x "$helper" ] && [ "$(basename "$helper")" != "$(basename "$framework" .framework)" ] \
        && sign "$helper"
    done
    sign "$version"
  done
done
