#!/usr/bin/env bash
# Points the sample at the AbleCredit SDK package.
#
#   scripts/use-sdk.sh remote [version]   public package, github.com/ablecredit/ablecredit-ios-sdk
#                                         (default: up to next major from 0.1.0)
#   scripts/use-sdk.sh local [path]       a local checkout of the SDK source
#                                         (default: ../ablecredit-ios, SDK developers only)
#   scripts/use-sdk.sh status             shows which one the project uses now
#
# Commit the project with the remote package. Use local only while developing the SDK itself.
set -euo pipefail

mode="${1:-}"
project="$(cd "$(dirname "$0")/.." && pwd)/AbleCreditSample.xcodeproj/project.pbxproj"

case "$mode" in
  status)
    if grep -q "isa = XCLocalSwiftPackageReference" "$project"; then
      echo "local: $(grep -m1 'relativePath = ' "$project" | sed -E 's/.*relativePath = "?([^";]*)"?;/\1/')"
    else
      echo "remote: $(grep -m1 'repositoryURL = ' "$project" | sed -E 's/.*repositoryURL = "?([^";]*)"?;/\1/') from $(grep -m1 'minimumVersion = ' "$project" | sed -E 's/.*minimumVersion = "?([^";]*)"?;/\1/')"
    fi
    exit 0
    ;;
  remote)
    version="${2:-0.1.0}"
    block="/* Begin XCRemoteSwiftPackageReference section */
		AC0000000000000000000E01 /* SDK package */ = {
			isa = XCRemoteSwiftPackageReference;
			repositoryURL = \"https://github.com/ablecredit/ablecredit-ios-sdk\";
			requirement = {
				kind = upToNextMajorVersion;
				minimumVersion = ${version};
			};
		};
/* End XCRemoteSwiftPackageReference section */"
    ;;
  local)
    path="${2:-../ablecredit-ios}"
    block="/* Begin XCLocalSwiftPackageReference section */
		AC0000000000000000000E01 /* SDK package */ = {
			isa = XCLocalSwiftPackageReference;
			relativePath = \"${path}\";
		};
/* End XCLocalSwiftPackageReference section */"
    ;;
  *)
    sed -n '2,10p' "$0"
    exit 1
    ;;
esac

BLOCK="$block" python3 - "$project" <<'PY'
import os, re, sys
path = sys.argv[1]
text = open(path).read()
pattern = re.compile(r"/\* Begin XC(Local|Remote)SwiftPackageReference section \*/.*?/\* End XC(Local|Remote)SwiftPackageReference section \*/", re.S)
if not pattern.search(text):
    sys.exit("SDK package reference not found in project.pbxproj")
open(path, "w").write(pattern.sub(lambda _: os.environ["BLOCK"], text, count=1))
PY
echo "SDK package set to: $mode"
echo "Close and reopen the project in Xcode, or run File > Packages > Reset Package Caches."
