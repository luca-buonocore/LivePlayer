# LivePlayer – server

Piccolo servizio FastAPI che gira sul PC di casa e fa da ponte tra l'app LivePlayer e YouTube, usando **yt-dlp come libreria Python**:

- cerca su YouTube (solo metadati);
- scarica **solo l'audio**, nel formato originale migliore compatibile con iOS (`bestaudio[ext=m4a]/bestaudio`), **senza ricodifica**;
- lo restituisce in streaming con `Content-Length` (e supporto `Range`);
- tiene una cache temporanea su disco che si svuota da sola (file non usati da più di 1 ora).

## Endpoint

| Metodo | Percorso | Auth | Descrizione |
|---|---|---|---|
| GET | `/health` | no | `{status, version, ytDlpVersion, jsRuntimeFound}` |
| GET | `/search?q=...&limit=10` | sì | lista di `{videoId, title, channel, durationSec, thumbnailUrl}` (`limit` 1–25) |
| GET | `/info/{videoId}` | sì | `{videoId, title, artist, durationSec, thumbnailUrl, ext}` |
| GET | `/download/{videoId}` | sì | file audio (`audio/mp4` per m4a) + header metadati |
| GET | `/metadata/{videoId}` | sì | titolo pulito, artista, album, n° traccia, anno, copertina quadrata, `rawTitle` (titolo YouTube originale) |
| GET | `/album/{albumId}/tracklist` | sì | solo la tracklist dal catalogo, senza cercare su YouTube (per "Controlla album") |
| GET | `/album/{albumId}` | sì | tracklist dell'album, ogni brano abbinato a un video YouTube (`videoId` null se non trovato) |
| POST | `/sync` | sì | sincronizzazione della libreria tra i dispositivi di un account (vedi sotto) |
| PUT/GET | `/sync/covers/{sha256}` | sì | foto delle playlist sincronizzate (l'id è lo SHA-256 dei byte) |

Autenticazione: header `X-Api-Key: <chiave>` (confrontato con `LP_API_KEY`). `/health` è pubblico, così l'app distingue "server irraggiungibile" da "chiave sbagliata".

Header di `/download` (valori **percent-encoded** UTF-8, da decodificare con `Uri.decodeComponent` lato app):
`X-LP-Title`, `X-LP-Artist`, `X-LP-Duration` (secondi), `X-LP-Thumbnail`, `X-LP-Ext`.

Errori: `401` chiave errata · `404` video non disponibile/privato · `422` parametri non validi · `502` errore di YouTube/yt-dlp.

### Metadati e album

- Le informazioni sull'album vengono dal catalogo pubblico di **Deezer** (gratis, senza chiave). Il server lo interroga e le tiene in memoria.
- Se il brano non è nel catalogo, il titolo YouTube viene pulito **in modo prudente**: si tolgono solo le parti tra parentesi o dopo "|" fatte di sole parole come *Official Audio/Video*, *Lyrics*, *Visualizer*, *Testo*, *HD*.
- Si tengono *feat.*, *Remix*, *Live*, *prod.* ecc.
- Il titolo originale torna sempre in `rawTitle`.
- Per gli album, ogni brano viene cercato su YouTube scegliendo il caricamento con la durata più vicina e scartando versioni live, cover e remix.
- Gli album già cercati restano salvati in `cache/albums/` (una settimana; un giorno se manca qualche brano): riaprirli è immediato, anche dopo il riavvio del PC. Le tracce di un album si cercano 8 alla volta.
- Un brano chiesto con `/metadata` e poi scaricato con `/download` chiede a YouTube una volta sola: le informazioni della prima richiesta valgono per 20 minuti.

### Account e sincronizzazione

- Nell'app, *Impostazioni → Account*, si accede con un nome (es. "Luca"). Tutti i dispositivi con lo stesso nome condividono libreria, playlist (con foto), modifiche ai brani e cronologia di ricerca. "Luca", "luca" e " LUCA " sono lo stesso account.
- Non c'è password: il server è già protetto dalla API key. Il nome serve solo a tenere separate le librerie di persone diverse.
- Ogni modifica ha un orario: vince la più recente. Le eliminazioni si propagano ("elimina ovunque").
- I brani mancanti si scaricano da soli, sempre, solo in Wi-Fi o mai, a seconda di quanto scelto nelle impostazioni dell'app.
- I dati stanno in `server/data/` (un file JSON per account, più le foto delle playlist). Si cambia con `LP_DATA_DIR`. **Non cancellarla:** è l'unica copia dello stato condiviso. Se succede, i dispositivi rimandano tutto al primo sync.

## Installazione (Windows)

Serve Python 3.11 o più recente.

```powershell
cd D:\liveplayer\server
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
copy .env.example .env
```

Poi apri `.env` e imposta `LP_API_KEY` con una chiave lunga e casuale:

```powershell
.\.venv\Scripts\python.exe -c "import secrets; print(secrets.token_urlsafe(32))"
```

### Deno (runtime JavaScript per YouTube)

Le versioni recenti di yt-dlp usano un runtime JavaScript esterno per risolvere le "challenge" di YouTube (firme e parametro `n`). Senza runtime alcuni video funzionano lo stesso, ma altri falliscono o hanno meno formati disponibili. yt-dlp usa **Deno** di default e lo trova da solo se è nel `PATH`.

```powershell
winget install --id DenoLand.Deno
```

Chiudi e riapri il terminale, poi verifica con `deno --version`. Anche `GET /health` lo indica (`"jsRuntimeFound": true`). Lo script del solver (`yt-dlp-ejs`) viene già installato da `yt-dlp[default]`.

## Avvio

```powershell
cd D:\liveplayer\server
.\.venv\Scripts\python.exe -m uvicorn liveplayer_server.main:create_app --factory --host 0.0.0.0 --port 8787
```

- `--host 0.0.0.0` serve per raggiungerlo dal telefono in Wi-Fi (`http://<IP-del-PC>:8787`). La prima volta Windows chiede di consentire l'accesso nel firewall: consenti sulle **reti private**.
- Se usi solo Tailscale con `tailscale serve` (vedi sotto), puoi usare `--host 127.0.0.1`: il server resta invisibile alla rete locale.
- Documentazione interattiva: `http://localhost:8787/docs`.

## Test

```powershell
cd D:\liveplayer\server
.\.venv\Scripts\python.exe -m pytest              # offline: nessuna rete, yt-dlp simulato
.\.venv\Scripts\python.exe -m pytest -m live      # reali: search, info e download di un video noto
```

Smoke test contro il server avviato:

```powershell
.\scripts\smoke_test.ps1 -ApiKey <la-tua-chiave>
```

## Aggiornare yt-dlp (quando YouTube rompe qualcosa)

YouTube cambia spesso e yt-dlp esce con fix molto frequentemente. Se search o download iniziano a fallire (errori `502`), la prima cosa da fare è:

```powershell
cd D:\liveplayer\server
.\.venv\Scripts\python.exe -m pip install -U "yt-dlp[default]"
```

Poi riavvia il server. `GET /health` mostra la versione in uso. Se non basta, aggiorna anche Deno (`winget upgrade DenoLand.Deno`).

## Raggiungere il server fuori casa: Tailscale

Tailscale crea una rete privata (VPN mesh) tra i tuoi dispositivi: **non serve aprire porte sul router** e il server non è mai esposto su Internet.

1. Installa Tailscale sul PC (`winget install Tailscale.Tailscale`) e fai login.
2. Installa l'app Tailscale su iPhone dall'App Store e fai login con lo **stesso account**.
3. Il PC ha ora un nome nella tailnet, ad es. `pc-casa`, e un IP `100.x.y.z`.

### Opzione A (consigliata): HTTPS con `tailscale serve`

iOS preferisce HTTPS. Con `tailscale serve`, Tailscale espone il server locale in HTTPS solo dentro la tua tailnet, con un certificato valido:

1. Nella console di amministrazione di Tailscale (<https://login.tailscale.com/admin/dns>) attiva **MagicDNS** e **HTTPS Certificates**.
2. Avvia il server con `--host 127.0.0.1 --port 8787`.
3. In un terminale:

   ```powershell
   tailscale serve --bg 8787
   ```

4. Tailscale mostra l'URL, ad es. `https://pc-casa.tailnet-1234.ts.net`. Questo è l'**URL del server** da inserire nelle impostazioni dell'app.

Per controllare o fermare: `tailscale serve status` / `tailscale serve reset`.

### Opzione B: HTTP diretto

Usa `http://pc-casa:8787` (o `http://100.x.y.z:8787`) con il server avviato su `--host 0.0.0.0`. L'app iOS includerà un'eccezione ATS per permettere HTTP, ma l'opzione A è più pulita.

> In entrambi i casi il PC deve essere acceso e il server avviato. La musica già scaricata funziona comunque offline sul telefono.

## Avvio automatico (opzionale)

Per avviarlo al login di Windows, crea un'attività in *Utilità di pianificazione* che esegue:

```
D:\liveplayer\server\.venv\Scripts\python.exe -m uvicorn liveplayer_server.main:create_app --factory --host 127.0.0.1 --port 8787
```

con "Inizia in" impostato a `D:\liveplayer\server`.

## Struttura

```
liveplayer_server/
  main.py     app FastAPI e route
  config.py   impostazioni da variabili d'ambiente / .env
  auth.py     controllo X-Api-Key
  ytdl.py     wrapper di yt-dlp (search, info, download) + mapping dei metadati
  cache.py    cache su disco, lock per video, pulizia automatica
  models.py   modelli JSON delle risposte
  sync.py     account e sincronizzazione della libreria (data/)
tests/        test offline (sorgente finta) e live (YouTube reale)
```
