# LivePlayer – app Flutter

App offline-first: libreria, playlist, coda e player funzionano senza rete. Il server di casa (`../server`) serve solo per cercare e scaricare brani nuovi (Fase 3).

## Prerequisiti (Windows)

- **Flutter**: installato in `C:\Users\Luca\dev\flutter`. Aggiungilo al PATH dell'utente:
  ```powershell
  [Environment]::SetEnvironmentVariable("Path", [Environment]::GetEnvironmentVariable("Path","User") + ";C:\Users\Luca\dev\flutter\bin", "User")
  ```
  Poi chiudi e riapri il terminale.
- **Modalità sviluppatore di Windows** (serve ai plugin): `start ms-settings:developers` → attiva.
- **Per provare su Windows**: Visual Studio 2022 Community con il carico di lavoro *Sviluppo di applicazioni desktop con C++*.
- **Per provare su Android**: Android Studio, poi da *Device Manager* crea un emulatore; infine `flutter doctor --android-licenses`.

Controlla tutto con `flutter doctor`.

## Comandi

```powershell
cd D:\liveplayer\app
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # rigenera il codice drift dopo modifiche alle tabelle
flutter analyze
flutter test
flutter run -d windows          # oppure: flutter run (con l'emulatore Android acceso)
```

## Struttura

```
lib/
  main.dart, app.dart        avvio, tema, tab + mini-player
  core/                      percorsi (relativi!), tema, testi, utility
  data/db/                   drift: tabelle e database
  data/repositories/         brani, playlist (posizioni sempre 0..n-1)
  data/library_service.dart  import file, eliminazione brano + file
  features/queue/            logica pura della coda (testata) + schermata
  features/player/           controller just_audio, mini-player, player full-screen
  features/library|playlists|search/
test/                        coda, ordinamento playlist (SQLite in memoria), ricerca locale
```

I percorsi dei file nel database sono sempre **relativi** alla cartella dati dell'app (`songs/…`, `covers/…`): su iOS il percorso assoluto del container cambia tra reinstallazioni.
