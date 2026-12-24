# indirgec

Mac için kişisel medya indirme ve kısa video düzenleme uygulaması. MP4 veya MP3 kaydedebilir, istediğin zaman aralığını seçebilir ve videoya zamanlanmış sözler ekleyebilirsin.

## İlk kurulum

Apple Silicon (M1 veya daha yeni), macOS 14 veya üzeri, internet bağlantısı ve [Homebrew](https://brew.sh/) gerekiyor. Terminal’de `/opt/homebrew/bin/brew --version` bir sürüm gösteriyorsa Homebrew hazırdır. Görünmüyorsa önce Homebrew sitesindeki kurulum adımlarını tamamla.

1. GitHub davetini kabul et ve bu depoda **Code → Download ZIP** seçeneğine tıkla.
2. ZIP’i **İndirilenler** klasöründe aç. Oluşan `indirgec-main` klasöründe **Kur.command** dosyasını çift tıkla.
3. Kurulum bitince indirgec açılır. Daha sonra Spotlight’ta **indirgec** yazarak açabilirsin.

Terminal’den kurmak istersen klasörün adını kontrol et ve şu komutu çalıştır.

```bash
/bin/bash "$HOME/Downloads/indirgec-main/Kur.command"
```

Betik eksik araçları Homebrew ile kurar, Python paketlerini uygulama içine indirir ve [Whisper modelini](https://huggingface.co/ggerganov/whisper.cpp/blob/main/ggml-large-v3-turbo-q5_0.bin) (574 MB) doğrular. Uygulama Mac’inde derlenir ve yerel olarak imzalanır. Apple tarafından noter onayı verilmiş hazır bir uygulama paketi değildir. Yalnızca güvendiğin kaynaktan gelen betikleri çalıştır.

## Kullanım

- **İndir** sekmesine bir bağlantı yapıştır. MP4 veya MP3 ile kaliteyi seç. Kısa bir klip için başlangıç ve bitiş zamanını gir. Dosyalar varsayılan olarak `~/Downloads/indirgec` klasörüne gider.
- **Düzenle** sekmesine video sürükle. **Kes** ile görüntüyü seç, istersen farklı bir ses ekle. Sözleri otomatik çıkarabilir veya elindeki metni zamanlayabilirsin. Dışa aktarmadan önce kelimeleri ve sürelerini kontrol et.
- Ses analizi Mac’inde çalışır. Bağlantının önizlemesi ve indirme için ilgili medya sitesine erişilir. Yalnızca kullanma iznin olan içerikleri işle.

## Güncelleme ve sorun giderme

- Güncel ZIP’i aç, açık projeni dışa aktar, indirgec’ten **⌘Q** ile çık ve yeni **Kur.command** dosyasını çalıştır. Betik önceki uygulamayı yedekler, geçerli modeli tekrar kullanır ve indirmelerine dokunmaz.
- Derleme araçları eksikse Terminal’de `xcode-select --install` çalıştırıp kurulumdan sonra tekrar dene.
- Uygulama `~/Applications/indirgec.app` içine kurulur. Kurulum tamamlanınca ZIP’i ve açtığın kaynak klasörünü kaldırabilirsin. Çalışırken Homebrew araçları ve Python 3.13 gerekir.
- Yalnızca derlemeyi sınamak için proje dizininde `bash Kur.command --build-only` çalıştır. Çıktı `.build` altındadır. Bu seçenek de eksik bağımlılıkları kurar.

SwiftUI arayüzü, FFmpeg, Node.js, yt-dlp, Pillow, Mutagen, whisper.cpp ve ggml kullanılır. Büyük model dosyası, medya dosyaları ve kişisel ayarlar depoya dahil değildir.
