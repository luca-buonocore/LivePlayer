# LivePlayer: cosa cambiare per allinearlo al brand Live

Da incollare nella chat di LivePlayer. La direzione grafica di LivePlayer resta com'è: queste sono solo le modifiche che servono perché stia nella famiglia Live.

## Non toccare

- Palette (Rosso Ossido #821D1D / #D0574F, fondo #121212), UI scura.
- Font: Syne, Manrope, Space Mono, Anton.
- Vinile, copertine, retro della copertina, "LIVEPLAYER RECORDS".
- Stile poster del Wrapped, maiuscole e Anton comprese: è contenuto editoriale, non interfaccia.

## 1. Icona dell'app (priorità alta)

Oggi è un vinile rosso con etichetta a spirale. Nella famiglia Live tutte le icone seguono lo stesso modello:
- fondo nero #161616;
- glifo a tratto spesso, arrotondato, nel colore del prodotto: per LivePlayer #D0574F;
- il glifo di LivePlayer è il giradischi con il braccio vero (piatto, disco e braccio con la testina);
- sotto i 60 px una versione semplificata: meno solchi, braccio più spesso.

Riferimento visivo: https://claude.ai/artifact/5NpSuGMAm1CcBxNzkNcdXN

È il cambiamento che conta di più: sulla schermata Home è l'unica cosa che lega LivePlayer a LiveBot e LiveFitness.

## 2. "Wrapped" diventa "Notes"

"Wrapped" è un nome di Spotify. Il nuovo nome è **Notes**, scritto sempre con l'anno ("Notes 2026"), così non sembra un'app di appunti.

- `lib/features/wrapped/wrapped_pages.dart:1252`: `'LIVEPLAYER WRAPPED'` diventa `'LIVEPLAYER NOTES $anno'`.
- `lib/features/wrapped/wrapped_screen.dart`, banner: il kicker `'WRAPPED'` diventa `'NOTES'`; il titolo "Il tuo 2026" resta.
- `wrapped_screen.dart:245`: `'Salva il tuo Wrapped'` diventa `'Salva Notes $anno'`.
- I nomi delle classi e della cartella (`wrapped/`) possono restare: l'utente non li vede.

## 3. Testi: asciutti e neutri

Regola Live: le app non dicono mai "io", non usano emoji e non fanno poesia; la personalità sta solo nei personaggi. Le Notes sono l'unica eccezione: lì il tono può restare caldo.

- `lib/core/strings.dart`: nel commento in cima il tono passa da "short, calm, a little poetic" a "short, dry, neutral; never first person".
- `emptyLibraryTitle`: `'La tua libreria è silenziosa.'` diventa `'Nessun brano in libreria.'`.
- `emptyLibraryBody`: `'Aggiungi musica…'` diventa `'Importa file audio o cerca online.'`. I puntini restano solo negli stati in corso ("Sincronizzo…" e simili), mai nelle frasi che invitano a fare qualcosa.
- `emptyPlaylist`: `'Questa playlist aspetta i suoi brani.'` diventa `'Playlist vuota. Aggiungi brani dalla libreria.'`.
- `rateLimited`: `'YouTube ha rallentato il server: riprovo tra poco.'` diventa `'Troppe richieste a YouTube. Nuovo tentativo tra poco.'`.
- `networkError`: `'Musica non raggiungibile.'` diventa `'Server non raggiungibile. Controlla la connessione.'`.
- Prima persona da togliere:
  - `album_check_controller.dart:359`: `'Non ho riscaricato "X".'` diventa `'Non riscaricato: "X".'`.
  - `album_check_screen.dart:242-243`: `'ho controllato solo file e doppioni'` diventa `'controllati solo file e doppioni'`.
  - `album_check_screen.dart:114`: `'Preparo il controllo…'` diventa `'Preparazione del controllo…'`.
  - `download_flow.dart:95`, `release_prompt.dart:71`, `remote_album_screen.dart:209`: `'Cerco …'` diventa `'Ricerca di …'`.

## 4. La barra (facoltativo, priorità bassa)

L'elemento grafico comune a tutta la famiglia Live è una barra piena con le estremità dritte, nello stile netto di LivePlayer. In LivePlayer potrebbe diventare l'indicatore della tab attiva e la barra di avanzamento dei download, nel colore #D0574F. Va fatto solo se non stona con il resto: LivePlayer ha già un linguaggio suo.

## Riferimento

Tutte le regole del brand sono in `brand/BRAND.md`.

## Regole da rispettare

- Mai un pallino rosso che pulsa vicino a "in ascolto": sembra una diretta. Se serve un segnale, mettilo accanto al titolo del brano.
- Mai "LIVE" da solo in maiuscolo.
- Zero emoji.
