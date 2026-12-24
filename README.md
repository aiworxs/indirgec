# indirgec

Mac için kişisel medya indirme ve kısa video düzenleme uygulaması. MP4 veya MP3 kaydedebilir, istediğin zaman aralığını seçebilir ve videoya zamanlanmış sözler ekleyebilirsin.

## Mac’e indir

**[indirgec 1.12’yi indir · Apple Silicon · macOS 26+](https://github.com/aiworxs/indirgec/releases/download/v1.12/indirgec-Mac-26-Apple-Silicon.zip)** · 620 MB · [Sürüm notları](https://github.com/aiworxs/indirgec/releases/tag/v1.12)

M1 veya daha yeni bir çip ve macOS 26 Tahoe veya üzeri gerekir. GitHub hesabı, Homebrew ve Terminal gerekmez.

1. Yukarıdaki bağlantıdan uygulamayı indir ve ZIP’i aç.
2. **indirgec** uygulamasını **Uygulamalar** klasörüne taşı.
3. Uygulamayı çift tıklayarak aç.

Uygulama yerel olarak imzalanmıştır. Apple noter onayı yoktur. İlk açılışta uyarı alırsan [Apple’ın açıklamasını](https://support.apple.com/tr-tr/guide/mac-help/mh40616/mac) incele. Yalnızca kaynağına güvendiğin uygulamaları aç.

**Code → Download ZIP** uygulamanın kaynak kodunu indirir. Hazır uygulama için yukarıdaki bağlantıyı kullan.

## Kullanım

- **İndir** sekmesine bir bağlantı yapıştır. MP4 veya MP3 ile kaliteyi seç. Kısa bir klip için başlangıç ve bitiş zamanını gir. Dosyalar varsayılan olarak `~/Downloads/indirgec` klasörüne gider.
- **Düzenle** sekmesine video sürükle. **Kes** ile görüntüyü seç, istersen farklı bir ses ekle. Sözleri otomatik çıkarabilir veya elindeki metni zamanlayabilirsin. Dışa aktarmadan önce kelimeleri ve sürelerini kontrol et.
- Ses analizi Mac’inde çalışır. Bağlantının önizlemesi ve indirme için ilgili medya sitesine erişilir. Yalnızca kullanma iznin olan içerikleri işle.

## Kaynak kodundan kurulum

Apple Silicon (M1 veya daha yeni), macOS 14 veya üzeri, internet bağlantısı ve [Homebrew](https://brew.sh/) gerekiyor. Terminal’de `/opt/homebrew/bin/brew --version` bir sürüm gösteriyorsa Homebrew hazırdır. Görünmüyorsa önce Homebrew sitesindeki kurulum adımlarını tamamla.

1. Bu depoda **Code → Download ZIP** seçeneğine tıkla.
2. ZIP’i **İndirilenler** klasöründe aç. Oluşan `indirgec-main` klasöründe **Kur.command** dosyasını çift tıkla.
3. Kurulum bitince indirgec açılır. Daha sonra Spotlight’ta **indirgec** yazarak açabilirsin.

Terminal’den kurmak istersen klasörün adını kontrol et ve şu komutu çalıştır.

```bash
/bin/bash "$HOME/Downloads/indirgec-main/Kur.command"
```

Betik eksik araçları Homebrew ile kurar, Python paketlerini uygulama içine indirir ve [Whisper modelini](https://huggingface.co/ggerganov/whisper.cpp/blob/main/ggml-large-v3-turbo-q5_0.bin) (574 MB) doğrular. Uygulama Mac’inde derlenir ve yerel olarak imzalanır. Apple tarafından noter onayı verilmiş hazır bir uygulama paketi değildir. Yalnızca güvendiğin kaynaktan gelen betikleri çalıştır.

### Kaynaktan derlenen sürümü güncelleme ve sorun giderme

- Güncel ZIP’i aç, açık projeni dışa aktar, indirgec’ten **⌘Q** ile çık ve yeni **Kur.command** dosyasını çalıştır. Betik önceki uygulamayı yedekler, geçerli modeli tekrar kullanır ve indirmelerine dokunmaz.
- Derleme araçları eksikse Terminal’de `xcode-select --install` çalıştırıp kurulumdan sonra tekrar dene.
- Uygulama `~/Applications/indirgec.app` içine kurulur. Kurulum tamamlanınca ZIP’i ve açtığın kaynak klasörünü kaldırabilirsin. Çalışırken Homebrew araçları ve Python 3.13 gerekir.
- Yalnızca derlemeyi sınamak için proje dizininde `bash Kur.command --build-only` çalıştır. Çıktı `.build` altındadır. Bu seçenek de eksik bağımlılıkları kurar.

SwiftUI arayüzü, FFmpeg, Node.js, yt-dlp, Pillow, Mutagen, whisper.cpp ve ggml kullanılır. Söz tanıma modeli hazır uygulamaya dahildir. Kişisel medya, ayarlar ve indirme geçmişi paylaşılmaz.

[Hazır paketteki bileşenler ve kaynakları](BILESENLER.md)
