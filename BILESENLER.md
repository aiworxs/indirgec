# indirgec 1.12 için dağıtım bilgileri

Apple Silicon paketindeki indirgec arayüzü ve yardımcı araçları bu projenin `src` klasöründeki kodu kullanır. Paket sürümü 14’tür. Hazır derlemede araç konumları uygulama içinden belirlenir. Swift arayüzü `Contents/Resources/runtime/bin/python3.13` yolunu, Python betikleri aynı dizindeki FFmpeg, ffprobe, Node.js ve whisper-cli programlarını kullanır. [Python başlatıcısı](packaging/python-main.c) çalışma dizininden bağımsız bir ortam açar. Python paketleri `Contents/Resources/engine` dizinindedir.

## Medya araçları

FFmpeg ve ffprobe ayrı süreçlerde çalışır. Paket, macOS 26 arm64 Homebrew derlemelerini içerir. Dinamik kütüphane yolları paket içindeki dosyaları bulacak şekilde değiştirilmiştir. Kaynak adresleri aşağıdadır. Sürümün derleme tarifleri, kontrol değerleri ve lisans metinleri uygulamanın `Contents/Resources/Licenses` klasöründedir.

- [dav1d](https://code.videolan.org/videolan/dav1d/-/archive/1.5.5/dav1d-1.5.5.tar.bz2)
- [ffmpeg](https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz)
- [lame](https://downloads.sourceforge.net/project/lame/lame/4.0/lame-4.0.tar.gz)
- [libvmaf](https://github.com/Netflix/vmaf/archive/refs/tags/v3.2.1.tar.gz)
- [libvpx](https://github.com/webmproject/libvpx/archive/refs/tags/v1.17.0.tar.gz)
- [mpg123](https://www.mpg123.de/download/mpg123-1.33.7.tar.bz2)
- [openssl@4](https://github.com/openssl/openssl/releases/download/openssl-4.1.0/openssl-4.1.0.tar.gz)
- [opus](https://ftp.osuosl.org/pub/xiph/releases/opus/opus-1.6.1.tar.gz)
- [svt-av1](https://gitlab.com/AOMediaCodec/SVT-AV1/-/archive/v4.3.0/SVT-AV1-v4.3.0.tar.bz2)
- [x264](https://code.videolan.org/videolan/x264/-/tree/b35605ace3ddf7c1a5d67a2eb553f034aef41d55)
- [x265](https://github.com/Multicorewareinc/x265/releases/download/4.3/x265_4.3.tar.gz)
- [xz](https://github.com/tukaani-project/xz/releases/download/v5.8.4/xz-5.8.4.tar.gz)

## Diğer bileşenler

- [whisper.cpp 1.9.6](https://github.com/ggml-org/whisper.cpp/tree/v1.9.6) ve içindeki ggml, Metal desteğiyle statik olarak derlendi. Bu sürümde `lyric-sync.cpp` içindeki haricî ggml yükleme çağrısı kaldırıldı.
- [Whisper large-v3-turbo](https://huggingface.co/ggerganov/whisper.cpp/blob/main/ggml-large-v3-turbo-q5_0.bin) modeli çevrimdışı ses çözümlemesi için pakete dahildir.
- [Node.js 24.16.0](https://nodejs.org/dist/v24.16.0/) ve [Python 3.13.2](https://www.python.org/downloads/release/python-3132/) arm64 olarak çalışır.
- [yt-dlp](https://github.com/yt-dlp/yt-dlp), [yt-dlp-ejs](https://github.com/yt-dlp/ejs), [Pillow](https://github.com/python-pillow/Pillow) ve [Mutagen](https://github.com/quodlibet/mutagen) dahil Python paketlerinin sürümleri ve lisansları uygulama içindeki `*.dist-info` klasörlerindedir.

## Dağıtım paketini yeniden oluşturmak için

Bu adımlar yalnızca paketi derleyen kişi içindir. Sürümdeki hazır uygulama bunları gerektirmez.

Derleme makinesinde macOS 26 arm64, Xcode, CMake, Homebrew FFmpeg 9.1, python.org Python 3.13 ve /usr/local/bin/node konumunda resmi Node.js 24.16.0 kullanıldı. Proje kökünde `bash Kur.command --build-only` çalıştır. Son satırdaki .app yolunu `bash packaging/build.sh "/tam/yol/indirgec.app"` komutuna ver. Betik söz tanıma araçlarını derler, Python ve medya araçlarını paketler, dinamik kütüphane yollarını denetler ve yerel imzalı ZIP oluşturur. Arşivin son satırda gösterilen SHA-256 değeri her derlemede farklı olabilir.
