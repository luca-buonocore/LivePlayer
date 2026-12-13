# LivePlayer (LP)

Player musicale personale per iPhone, offline-first, con un server di casa basato su yt-dlp per cercare e scaricare brani.

| Cartella | Contenuto | Stato |
|---|---|---|
| [`server/`](server/README.md) | FastAPI + yt-dlp: ricerca, download audio, cache | Fase 1 ✅ |
| `app/` | App Flutter (iOS, con test su Android e Windows) | Fasi 2–5 ✅ |
| [`docs/`](docs/INSTALL_IPHONE.md) | Installazione su iPhone senza Mac | Fase 6 ✅ |
| [`codemagic.yaml`](codemagic.yaml) | Build iOS `.ipa` non firmata su Codemagic | Fase 6 ✅ |
| [`.github/workflows/ios.yml`](.github/workflows/ios.yml) | La stessa build su GitHub Actions | Fase 6 ✅ |
| [`.github/workflows/windows.yml`](.github/workflows/windows.yml) | Installer Windows (app + server) su GitHub Actions | ✅ |

## Installare su iPhone

Build su GitHub Actions o Codemagic (IPA non firmato) e firma da Windows con Sideloadly:
tutti i passi in [docs/INSTALL_IPHONE.md](docs/INSTALL_IPHONE.md).
Per aggiornare o rinnovare la firma ogni 7 giorni, installa **sopra** l'app esistente:
se la cancelli, perdi brani e playlist.
