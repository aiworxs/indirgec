#!/bin/bash
# Maintainer build for macOS 26. End users can download the resulting application.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
if [[ $# != 1 || ! -d "$1/Contents/Resources/engine" ]]; then
    echo "Önce bash Kur.command --build-only çalıştır. Ardından oluşan .app yolunu bash packaging/build.sh komutuna argüman olarak ver." >&2
    exit 1
fi
base=$(cd "$1/Contents/Resources" && pwd)
py=/Library/Frameworks/Python.framework/Versions/3.13/bin/python3.13
[[ $(uname -m) == arm64 && -x "$py" && -x /usr/local/bin/node ]] || exit 1
[[ $(/usr/local/bin/node --version) == v24.16.0 ]] || { echo 'Node.js 24.16.0 gerekli'; exit 1; }
mkdir -p "$repo/.build"
stage=$(mktemp -d "$repo/.build/portable.XXXXXXXX")
cd "$stage"
fetch() {
    curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location --retry 3 --output "$1" "$2"
    printf '%s  %s\n' "$3" "$1" | shasum -a 256 -c -
}
fetch whisper.tar.gz https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/v1.9.6 7ab15dc88022d2425ad94dcffd8abbf1b6d7018089b4e48d6b40780738e0b445
fetch model-LICENSE https://raw.githubusercontent.com/openai/whisper/main/LICENSE b5d65a59060e68c4ff940e1eddfa6f94b2d68fdf58ed7f4dd57721c997e35e9d
fetch openssl-3-LICENSE https://raw.githubusercontent.com/openssl/openssl/openssl-3.0/LICENSE.txt 7d5450cb2d142651b8afa315b5f238efc805dad827d91ba367d8516bc9d49e7a
fetch node-LICENSE https://raw.githubusercontent.com/nodejs/node/v24.16.0/LICENSE 4573185d56580da2b890ba34a85a409257640f1c5632eade4300137266194d18
tar -xzf whisper.tar.gz
cp "$repo/packaging/CMakeLists.txt" "$repo/packaging/python-main.c" .
sed '/ggml_backend_load_all_from_path/d' "$repo/src/lyric-sync.cpp" >lyric-sync.cpp
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF \
    -DGGML_CPU_ARM_ARCH=armv8.4-a+dotprod -DGGML_METAL_EMBED_LIBRARY=ON \
    -DGGML_OPENMP=OFF -DGGML_BLAS=ON -DGGML_BLAS_VENDOR=Apple -DGGML_CCACHE=OFF \
    -DWHISPER_BUILD_EXAMPLES=ON -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF \
    "-DCMAKE_C_FLAGS=-ffile-prefix-map=$PWD=." "-DCMAKE_CXX_FLAGS=-ffile-prefix-map=$PWD=."
cmake --build build --target whisper-cli lyric-sync -j 6
"$py" -B "$repo/packaging/assemble.py" "$base"
res=send/indirgec.app/Contents/Resources
python="$res/runtime/bin/python3.13"
clang -Os -arch arm64 -I/Library/Frameworks/Python.framework/Versions/3.13/include/python3.13 python-main.c "$res/runtime/lib/libpython3.13.dylib" -Wl,-headerpad_max_install_names -o "$python"
install_name_tool -change @loader_path/libpython3.13.dylib @loader_path/../lib/libpython3.13.dylib "$python"
codesign --force -s - "$python"
"$python" -I -B -c 'import sys,ssl,os; print(sys.executable,ssl.OPENSSL_VERSION,sys.path);assert all(p.startswith(sys.prefix) for p in sys.path)'
"$python" -I -B -m pip --version
"$python" -I -B "$res/worker.py" version
app=send/indirgec.app
"$py" -B "$repo/packaging/check.py" "$app"
codesign -fs - "$app"
codesign --verify --deep --strict "$app"
zipfile="$PWD/indirgec-Mac-26-Apple-Silicon.zip"
ditto -c -k --norsrc --keepParent "$app" "$zipfile"
shasum -a 256 "$zipfile"
