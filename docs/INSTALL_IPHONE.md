# Installare LivePlayer su iPhone (senza Mac)

Il Mac lo fa Codemagic nel cloud: compila l'app e produce `LivePlayer.ipa`, **non firmato**.
La firma la fa Sideloadly su Windows, con il tuo Apple ID gratuito.

```
GitHub (codice) ──► GitHub Actions o Codemagic (build iOS) ──► LivePlayer.ipa ──► Sideloadly (firma) ──► iPhone
```

> **La regola più importante:** per aggiornare o rinnovare l'app, **installa sopra quella
> esistente, non cancellarla mai.** Brani scaricati, playlist e coda vivono dentro l'app:
> se la elimini dall'iPhone, li perdi.

---

## 1. Una volta sola: il codice su GitHub

Codemagic prende il codice da un repository Git. Va bene un repository **privato**.

1. Crea un repository vuoto su <https://github.com/new> (es. `liveplayer`, *Private*, senza README).
2. Nella cartella del progetto:

```powershell
cd D:\liveplayer
git add .
git commit -m "LivePlayer"
git branch -M main
git remote add origin https://github.com/<tuo-utente>/liveplayer.git
git push -u origin main
```

Il file `.gitignore` esclude già cache, build, ambiente Python e `server/.env` (dove c'è la
API key del server): la chiave non finisce su GitHub.

## 2. Una volta sola: Codemagic

1. Registrati su <https://codemagic.io> con l'account GitHub (il piano gratuito basta: include
   minuti di build su Mac ogni mese).
2. **Add application** → GitHub → scegli il repository `liveplayer`.
3. Come tipo di progetto scegli **Flutter App** e, quando chiede la configurazione, **codemagic.yaml**:
   il file è già nella cartella principale del repository.
4. Non serve configurare nessun certificato o firma: il workflow compila con `--no-codesign`.

## 3. Ogni volta: fare la build

1. Su Codemagic apri l'app → **Start new build** → workflow **iPhone (IPA non firmato)** →
   branch `main` → **Start**.
   (In alternativa: `git tag v1.0.1` e `git push --tags` avviano la build da soli.)
2. Dura circa 10–20 minuti. Il workflow:
   - scarica i pacchetti Flutter;
   - esegue `flutter analyze` e i test (se falliscono, la build si ferma: meglio saperlo prima);
   - compila con `flutter build ios --release --no-codesign`;
   - mette `Runner.app` in `Payload/` e lo comprime in `LivePlayer.ipa`.
3. A build finita, nella sezione **Artifacts** scarica `LivePlayer.ipa`.

## 3b. In alternativa: GitHub Actions (senza Codemagic)

Il repository contiene anche `.github/workflows/ios.yml`, che fa la stessa build su un Mac di
GitHub. Non serve nessun account in più: basta il repository su GitHub.

1. Su GitHub apri il repository → scheda **Actions** → **iPhone (IPA non firmato)** →
   **Run workflow** → branch `main` → **Run workflow**.
   (Anche qui un tag `v…` la avvia da sola.)
2. Dura circa 10–20 minuti. A build verde, in fondo alla pagina della build, sezione
   **Artifacts**, scarica **LivePlayer-ipa**: è uno `.zip` che contiene `LivePlayer.ipa`
   (estrailo prima di darlo a Sideloadly). L'artifact resta scaricabile per 30 giorni.

Minuti: con un repository privato il piano gratuito di GitHub include 2000 minuti al mese, ma
quelli su Mac contano 10 volte, quindi sono circa **200 minuti Mac al mese**: una decina di
build. Per questo il workflow parte solo a mano o con un tag, non a ogni push.

## 4. Una volta sola: preparare Windows e l'iPhone

**Sul PC**

1. Installa **iTunes** e **iCloud** dal sito Apple, *non* dal Microsoft Store
   (Sideloadly ha bisogno delle versioni "classiche"):
   - <https://www.apple.com/itunes/download/win64>
   - <https://support.apple.com/it-it/103232> (iCloud per Windows, versione dal sito)
2. Installa **Sideloadly**: <https://sideloadly.io>.

**Sull'iPhone**

1. Collega l'iPhone al PC con il cavo, sbloccalo e tocca **Autorizza** ("Fidati di questo computer").
2. Attiva la **Modalità sviluppatore** (iOS 16 o successivo):
   *Impostazioni → Privacy e sicurezza → Modalità sviluppatore* → attiva → l'iPhone si riavvia →
   conferma **Attiva**.
   Se la voce non c'è ancora, compare dopo il primo tentativo di installazione con Sideloadly.

## 5. Installare l'IPA con Sideloadly

1. Apri Sideloadly con l'iPhone collegato: in alto compare il telefono.
2. Trascina `LivePlayer.ipa` nella finestra.
3. In **Apple account** scrivi il tuo Apple ID.
   Usa sempre **lo stesso** Apple ID: con un altro l'app risulterebbe diversa e ripartiresti da zero.
4. In **Advanced options** lascia il **Bundle ID** com'è (`com.luca.liveplayer`): se cambia,
   l'iPhone la tratta come un'app nuova e i dati non si ritrovano.
5. Premi **Start** e inserisci la password dell'Apple ID quando Sideloadly la chiede
   (va solo ad Apple, per creare il certificato gratuito; se hai la verifica in due passaggi,
   conferma il codice che arriva sui tuoi dispositivi).
6. Al termine compare **Done**.

**Primo avvio:** l'iPhone dirà che lo sviluppatore non è attendibile. Vai in
*Impostazioni → Generali → VPN e gestione dispositivi* → tocca il tuo Apple ID →
**Autorizza "…"** → conferma. Ora l'app si apre.

**Collegare il server:** nell'app apri *Libreria → ⚙ Impostazioni*, inserisci indirizzo
del server e API key, poi **Salva e prova**. Fuori casa usa l'indirizzo Tailscale
(vedi [server/README.md](../server/README.md#raggiungere-il-server-fuori-casa-tailscale)).
La prima volta iOS chiede il permesso di accedere alla **rete locale**: rispondi **Consenti**,
altrimenti il server di casa sul Wi-Fi non è raggiungibile.

## 6. Ogni 7 giorni: rinnovare la firma

Con un Apple ID gratuito la firma dura **7 giorni**: dopo, l'app non si apre più
(i dati restano lì, intatti).

Per rinnovarla **non cancellare l'app**: rifai il punto 5 con lo stesso `.ipa` (o uno più
nuovo) e lo stesso Apple ID. Sideloadly la installa sopra quella esistente e tutto rimane:
brani, playlist, coda, impostazioni.

Per non doverci pensare: in Sideloadly, dopo un'installazione, attiva l'aggiornamento
automatico (*Auto-refresh*): con il PC acceso e l'iPhone sulla stessa rete Wi-Fi (o collegato)
rinnova la firma da solo prima che scada.

Limiti dell'account gratuito da sapere:
- al massimo **3 app** installate così contemporaneamente;
- al massimo **10 App ID** nuovi ogni 7 giorni (rinnovare LivePlayer non ne consuma di nuovi,
  perché il Bundle ID resta lo stesso).

## 7. Aggiornare l'app dopo una modifica al codice

1. `git commit` e `git push` delle modifiche.
2. Nuova build su GitHub Actions o Codemagic (punto 3 o 3b), scarica il nuovo `LivePlayer.ipa`.
3. Installalo con Sideloadly **sopra** quella esistente (punto 5). I dati restano.

Il database dell'app si aggiorna da solo alle nuove versioni (migrazioni di Drift):
non serve fare nulla.

## Problemi comuni

| Problema | Soluzione |
|---|---|
| La build Codemagic resta in *waiting* | Coda dei Mac gratuiti di Codemagic: usa GitHub Actions (punto 3b). |
| La build si ferma ai test | Apri il log del passo *Analyze and test*: lo stesso errore si vede sul PC con `flutter test` nella cartella `app`. |
| Errore CocoaPods / SwiftPM nella build | Fissa la versione di Flutter (`flutter: 3.50.1` in `codemagic.yaml`, `flutter-version: 3.50.1` in `.github/workflows/ios.yml`, quella usata in sviluppo) e rilancia. |
| Sideloadly non vede l'iPhone | Cavo dati (non solo ricarica), iPhone sbloccato, "Autorizza" accettato, iTunes installato dal sito Apple. |
| "Unable to verify app" / l'app non si apre | La firma è scaduta (7 giorni) o il profilo non è autorizzato: reinstalla con Sideloadly e controlla *VPN e gestione dispositivi*. |
| "Maximum number of apps" | Hai già 3 app firmate con l'account gratuito: rimuovine una che non usi (non LivePlayer). |
| L'app parte ma il server non risponde | Controlla in Impostazioni → *Salva e prova*; permesso **Rete locale** attivo in *Impostazioni → Privacy e sicurezza → Rete locale*; fuori casa Tailscale acceso sul telefono. |
| La musica si ferma a schermo bloccato | Non dovrebbe: il permesso di riproduzione in background è già nell'app. Se succede, segnalalo con il modello di iPhone e la versione di iOS. |
