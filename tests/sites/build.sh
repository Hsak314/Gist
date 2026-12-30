#!/bin/bash
# Compiles the app's own page code on Linux, with stand-ins for what only a Mac has:  bash tests/sites/build.sh folder  makes folder/save
set -eu -o pipefail
here=$(cd "$(dirname "$0")" && pwd); out=$1; swift=${SWIFTC:-swiftc}
mkdir -p "$out/mods" "$out/src"; rm -f "$out"/src/*.swift; cd "$out"
$swift -emit-module -emit-library -module-name AppKit -o mods/libAppKit.so -emit-module-path mods/AppKit.swiftmodule "$here/linux/AppKit.swift"
$swift -emit-module -emit-library -module-name UniformTypeIdentifiers -I mods -L mods -lAppKit -o mods/libUniformTypeIdentifiers.so -emit-module-path mods/UniformTypeIdentifiers.swiftmodule "$here/linux/UniformTypeIdentifiers.swift"
for f in Allowance Original Page PageBlocks PageSaver Post Item; do   # small differences between Linux's Foundation and macOS's
  { echo 'import FoundationNetworking'; echo "#sourceLocation(file: \"$f.swift\", line: 1)"
    sed 's/= Progress()/= Progress(totalUnitCount: 0)/; s/NSTextCheckingResult.CheckingType.link.rawValue/0/' "$here/../../Sources/$f.swift"; } > "src/$f.swift"
done
$swift -swift-version 5 -parse-as-library -I mods -L mods -lAppKit -lUniformTypeIdentifiers -Xlinker -rpath -Xlinker "$out/mods" -o save src/*.swift "$here/linux/Downloads.swift" "$here/linux/Save.swift" -v || { echo RETRY; $swift -frontend -typecheck -swift-version 5 -parse-as-library -I mods src/*.swift "$here/linux/Downloads.swift" "$here/linux/Save.swift"; exit 1; }
