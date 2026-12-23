#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
occt="$(brew --prefix opencascade)"
cmake -S engine -B build/engine -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=27.0 -DCMAKE_PREFIX_PATH="$occt"
cmake --build build/engine --parallel
staging="$(mktemp -d /private/tmp/foxium-build.XXXXXXXX)"
trap 'rm -r -- "$staging"' EXIT
bundle="$staging/Foxium.app/Contents"
mkdir -p "$bundle/MacOS" "$bundle/Resources"
cp examples/Transmision.foxium "$bundle/Resources/"
cp app/Info.plist "$bundle/Info.plist"
link=(-L "$occt/lib" -lTKHLR -lTKGeomAlgo -lTKPrim -lTKBO -lTKFillet -lTKOffset -lTKMesh -lTKDESTEP -lTKDESTL
      -lTKernel -lTKMath -lTKGeomBase -lTKXSBase -lTKBRep -lTKG3d -lTKTopAlgo -lc++)
compile=(-module-cache-path build/swift-cache -swift-version 5 -target arm64-apple-macosx27.0 -O
         -I engine/include app/*.swift build/engine/libFoxiumEngine.a)
swiftc "${compile[@]}" "${link[@]}" -o "$bundle/MacOS/Foxium"
if [[ -x build/mcp/debug/FoxiumMCP ]]; then
    mkdir -p "$bundle/Helpers"
    cp build/mcp/debug/FoxiumMCP "$bundle/Helpers/foxium-mcp-server"
    for resources in build/mcp/debug/*.bundle; do
        if [[ -d "$resources" ]]; then
            cp -R "$resources" "$bundle/Helpers/"
        fi
    done
    codesign --force --sign - "$bundle/Helpers/foxium-mcp-server"
fi
python3 scripts/bundle-libraries.py "$bundle" "$occt/lib" "$(brew --prefix)/lib"
codesign --verify --deep --strict "$staging/Foxium.app"
ditto --noextattr "$staging/Foxium.app" build/Foxium.app
ditto -c -k --keepParent --norsrc "$staging/Foxium.app" build/Foxium-arm64.zip
if [[ "${1:-}" == "--test" ]]; then
    if [[ "${FOXIUM_TEST_CODEX:-}" == 1 && ! -x "$bundle/Helpers/foxium-mcp-server" ]]; then
        echo "Compila FoxiumMCP antes de probar Codex." >&2
        exit 1
    fi
    ctest --test-dir build/engine --output-on-failure
    build/engine/foxium-check "$staging"
    python3 tests/stl_check.py "$staging/plate.stl"
    swiftc "${compile[@]}" -D FOXIUM_TEST tests/WorkspaceChecks.swift "${link[@]}" -o "$staging/workspace-check"
    FOXIUM_TEST_HELPER="$bundle/Helpers/foxium-mcp-server" "$staging/workspace-check" "$staging/workspace.stl"
    python3 tests/stl_check.py "$staging/workspace.stl"
fi
