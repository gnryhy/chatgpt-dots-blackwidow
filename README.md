# Natasha Mini Panel

macOS masaüstünde animasyonlu avatar, sohbet balonu ve isteğe bağlı pencere eşliği için kaynak kod. Arayüz Swift ve AppKit, yerel MCP köprüsü Python ile yazılmıştır.

## Kaynakları doğrulama

Xcode komut satırı araçları kurulu bir Mac üzerinde proje kökünden çalıştırın.

```sh
xcrun swiftc -target "$(uname -m)-apple-macos14.0" -typecheck Sources/*.swift
xcrun swiftc -typecheck Bridge/Kasa.swift
python3 -B Tests/test_bridge.py
```

Köprü testi Pillow gerektirir. Geçici veritabanı, yerel HTTP sunucusu, yapay bir görüntü ve simüle edilmiş bir geri çağrı kullanır.

## Dağıtım kapsamı

Bu depo kaynak kodunu içerir. Çalışan uygulama paketini oluşturmak için avatar ve animasyon kareleri ile uyumlu bir tünel istemcisi ayrıca gerekir. Kimlik bilgileri, uygulama verileri ve görsel varlıklar yerel ortamda tutulur.

Yeni bir klonda dosya ve sır kontrollerini etkinleştirmek için `git config --local core.hooksPath .githooks` çalıştırın. Her yayın öncesi eklenecek içeriği ve commit kimliğini ayrıca gözden geçirin.
