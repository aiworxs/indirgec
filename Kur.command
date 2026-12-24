#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
fail() { printf '\n%s\n' "$*" >&2; exit 1; }
mode=${1:-install}
case "$mode" in
    install|--build-only) ;;
    *) fail "Kullanım  bash Kur.command [--build-only]" ;;
esac
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] || fail 'Apple Silicon bir Mac ve Rosetta kullanmayan Terminal gerekiyor.'
[[ $(sw_vers -productVersion | cut -d. -f1) -ge 14 ]] || fail 'macOS 14 veya daha yeni bir sürüm gerekiyor.'
[[ $EUID -ne 0 ]] || fail 'Kurulumu kendi hesabından, sudo kullanmadan çalıştır.'
[[ -x /opt/homebrew/bin/brew ]] || fail 'Önce https://brew.sh adresinden Homebrew kur, ardından Kur.command dosyasını tekrar çalıştır.'
xcode-select -p >/dev/null 2>&1 || fail 'Terminal’de xcode-select --install komutunu çalıştır. Kurulum bitince yeniden dene.'

apps="$HOME/Applications"
target="$apps/indirgec.app"
check_target() {
    if [[ -e "$target" || -L "$target" ]]; then
        [[ ! -L "$target" && "$(plutil -extract CFBundleIdentifier raw "$target/Contents/Info.plist")" == local.tini.mediadownloader ]] || fail "Farklı bir uygulama bulundu. Kurulum durdu. $target"
        if pgrep -x indirgec >/dev/null; then
            fail 'Açık projeni kaydet ve indirgec’ten ⌘Q ile çıkıp kurulumu yeniden çalıştır.'
        fi
    fi
}
if [[ "$mode" == install ]]; then check_target; fi
echo '1/4  Gerekli araçlar kontrol ediliyor…'
python=/opt/homebrew/opt/python@3.13/bin/python3.13
missing=()
if [[ ! -x "$python" ]]; then
    if [[ -x /Library/Frameworks/Python.framework/Versions/3.13/bin/python3.13 ]]; then
        python=/Library/Frameworks/Python.framework/Versions/3.13/bin/python3.13
    else
        missing+=(python@3.13)
    fi
fi
[[ -x /opt/homebrew/bin/ffmpeg && -x /opt/homebrew/bin/ffprobe ]] || missing+=(ffmpeg)
[[ -x /opt/homebrew/bin/node ]] || missing+=(node)
[[ -x /opt/homebrew/bin/whisper-cli ]] || missing+=(whisper.cpp)
[[ -e /opt/homebrew/opt/ggml/include/ggml-backend.h ]] || missing+=(ggml)
if (( ${#missing[@]} )); then
    echo "Homebrew paketleri  ${missing[*]}"
    brew install "${missing[@]}"
fi
"$python" -I -B -m pip --version
node --version
ffprobe -version >/dev/null
encoders=$(ffmpeg -hide_banner -encoders)
[[ "$encoders" == *libx264* && "$encoders" == *libmp3lame* ]] || fail 'FFmpeg için libx264 ve libmp3lame gerekli.'
[[ -x /opt/homebrew/bin/whisper-cli ]] || fail 'whisper-cli bulunamadı. Homebrew kurulumunu kontrol et.'
mkdir -p .build
stage=$(mktemp -d "$PWD/.build/stage.XXXXXXXX")
app="$stage/indirgec.app"
bin="$app/Contents/MacOS"
res="$app/Contents/Resources"
mkdir -p "$bin" "$res"
cp resources/Info.plist "$app/Contents/"
plutil -insert IndirgecPython -string "$python" "$app/Contents/Info.plist"
cp resources/indirgec.icns src/worker.py src/studio.py "$res/"
echo '2/4  İndirme ve düzenleme araçları hazırlanıyor…'
"$python" -I -B -m pip install --isolated --disable-pip-version-check --no-compile \
    --only-binary=:all: --target "$res/engine" -r requirements.txt
"$python" -I -B -c 'import sys;sys.path.insert(0,sys.argv[1]); import yt_dlp,yt_dlp_ejs,mutagen,PIL.ImageFont' "$res/engine"

echo '3/4  Söz tanıma modeli kontrol ediliyor…'
model=ggml-large-v3-turbo-q5_0.bin
hash=394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2
valid_model() {
    [[ -f "$1" ]] && [[ "$(shasum -a 256 "$1" | cut -d' ' -f1)" == "$hash" ]]
}
previous="${INDIRGEC_MODEL:-$target/Contents/Resources/$model}"
if valid_model "$previous"; then
    cp "$previous" "$res/$model"
else
    echo 'Söz tanıma modeli indiriliyor (574 MB)…'
    curl --fail --location --proto '=https' --proto-redir '=https' --retry 3 --progress-bar \
        "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$model" -o "$res/$model"
fi
valid_model "$res/$model" || fail 'Model doğrulanamadı. İnternet bağlantını kontrol edip kurulumu yeniden çalıştır.'

echo '4/4  indirgec derleniyor…'
clang++ -std=c++17 -O2 -target arm64-apple-macosx14.0 \
    -I/opt/homebrew/opt/whisper.cpp/include -I/opt/homebrew/opt/ggml/include \
    -L/opt/homebrew/opt/whisper.cpp/lib -L/opt/homebrew/opt/ggml/lib \
    src/lyric-sync.cpp -lwhisper -lggml -lggml-base -o "$bin/lyric-sync"
codesign --force --sign - "$bin/lyric-sync"
swiftc -parse-as-library -module-cache-path "$PWD/.build/SwiftCache" -target arm64-apple-macosx14.0 \
    src/indirgec.swift src/Studio.swift src/Hook.swift -o "$bin/indirgec"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
"$python" -I -B "$res/worker.py" version
if [[ "$mode" == --build-only ]]; then
    echo "Derleme tamamlandı  $app"
    exit 0
fi
mkdir -p "$apps"
check_target
backup=""
if [[ -e "$target" ]]; then
    backup=$(mktemp -d "$apps/.indirgec-previous.XXXXXXXX")
    mv "$target" "$backup/indirgec.app"
    echo "Önceki sürüm  $backup/indirgec.app"
fi
if ! mv "$app" "$target"; then
    if [[ -n "$backup" ]]; then mv "$backup/indirgec.app" "$target"; fi
    fail 'Uygulama taşınamadı.'
fi
rmdir "$stage"
echo "Kuruldu  $target"
open "$target"
