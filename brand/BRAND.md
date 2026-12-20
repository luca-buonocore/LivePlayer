# Live — Brand book (versione testuale)

Fonte di verità per chi scrive codice o testi per le app Live. Versione visiva: `brand/fase5-brand-book.html`.
Se una regola qui è in conflitto con un'abitudine del codice esistente, vale questa. Eccezioni solo dove scritto.

## 1. Strategia

- **Live** è un ecosistema di app personali: LivePlayer (musica, vinile), LiveBot (agenti AI, Jarvis), LiveFitness (allenamento), e quelle che verranno.
- **Posizionamento:** per chi vuole vivere come vuole e non come decide una piattaforma, Live è un ecosistema di strumenti personali fatti con cura, che lavorano per te e non per un'azienda.
- **Claim:** `Own the way you live.`
- **Pronuncia:** "liv" (il verbo vivere), mai "laiv" (la diretta).
- **Regola del mix:** l'*Autonomia* decide cosa diciamo (ogni app ti restituisce qualcosa che oggi è in mano a una piattaforma); la *Presenza* decide come lo diciamo (cura, ritmo, materia). Dosaggio 65/35.
- **Valori:** Tuo · Fatto con cura · Al tuo ritmo.
- **Personalità:** sicura ma non arrogante; diretta ma calda; curata ma non preziosa; competente ma mai tecnica.
- **Cosa Live non è:**
  - una piattaforma che ti trattiene;
  - streaming o diretta;
  - hype da AI: niente "magia", niente scintille;
  - un coach che fa leva sul corpo;
  - una crociata anti Big Tech;
  - una startup tutta emoji;
  - nostalgia retrò: niente legno finto, niente texture anni '70.
- **Lingua:** brand in inglese (nomi, claim); app localizzate in italiano e inglese.

## 2. Architettura e nomi

| Livello | Nomi | Regola |
|---|---|---|
| Masterbrand | Live | Solo il logo e il claim. Portfolio, siti, presentazioni. Mai al posto del nome di un'app. |
| Prodotti | LivePlayer, LiveBot, LiveFitness | `Live` + una parola inglese, attaccate, iniziali maiuscole. Mai "Live Player", "Livebot", "LIVEFITNESS" nei testi. |
| Personaggi | Jarvis, Mira, Otto, Vera, Bruno | Vivono dentro le app, non sono app. Nomi umani, 2 sillabe, iniziali diverse, niente nomi famosi. Jarvis è un'eccezione storica, da rinominare se Live diventa pubblico. |

I personaggi app per app:
- **LiveBot:** Jarvis (assistente) e la crew di sviluppo Mira (PM), Otto (engineer), Vera (reviewer).
- **LiveFitness:** Bruno (mascotte).
- **LivePlayer:** nessun personaggio.

## 3. Logo

- Il logo è la parola `live`, minuscola, disegnata a tratto spesso e **netto**: estremità tagliate dritte, `v` piena con il fondo piatto sulla linea di base. Il puntino della i è un **quadratino** 13×13, largo quanto il tratto: niente nel logo è tondo.
- SVG (riquadro 200×100):
  ```svg
  <svg viewBox="0 0 200 100" role="img" aria-label="live"><g fill="none" stroke="INK" stroke-width="13" stroke-linecap="butt" stroke-linejoin="miter"><path d="M18 5.5 V92.5"/><path d="M48 35.5 V92.5"/><path d="M128.5 64 H181 A23 23 0 1 0 174 81"/></g><path d="M62.3 35.5 H76.8 L94 69.9 L111.2 35.5 H125.7 L97.2 92.5 H90.8 Z" fill="INK"/><rect x="41.5" y="10.5" width="13" height="13" fill="DOT"/></svg>
  ```
- `INK` = `#0E0E0E` su chiaro, `#F5F5F5` su scuro.
- `DOT` = uguale a INK nel masterbrand. Dentro un'app è il colore del prodotto: LivePlayer `#D0574F`, LiveBot `#2346D6`, LiveFitness `#0F8A4F`.
- Spazio libero attorno al logo: metà della sua altezza su ogni lato.
- Dimensione minima: 16 px di altezza su schermo, 6 mm in stampa.
- **Mai:**
  - in maiuscolo ("LIVE");
  - riscritto con un font;
  - stirato, inclinato, con ombre o contorni;
  - con le estremità arrotondate (è la versione vecchia);
  - con il puntino che pulsa o lampeggia.

## 4. Icone

### Icone delle app
- Riquadro 120×120, raggio 26.8.
- Fondo: sfumatura verticale da `#262626` a `#121212`.
- Glifo a tratto 6/120, estremità arrotondate, nella versione *chiara* del colore del prodotto.
- Glifo per app:
  - **LivePlayer:** giradischi con il braccio vero (piatto, perno con contrappeso, braccio, testina). Sotto i 60 px si usa la versione semplificata: tratto 9, senza contrappeso né testina.
  - **LiveBot:** testa di robot con antenna.
  - **LiveFitness:** kettlebell pieno, con un taglio orizzontale nel colore del fondo sotto la metà (è l'icona dell'app LiveFitness).

Glifi, nel riquadro 120×120 (`c` = colore chiaro del prodotto):
```svg
<!-- LivePlayer, da 60 px in su -->
<circle cx="50" cy="66" r="28" fill="none" stroke="c" stroke-width="6"/><circle cx="50" cy="66" r="5" fill="c"/><rect x="86" y="13" width="12" height="9" rx="3" fill="c"/><circle cx="92" cy="30" r="7" fill="c"/><path d="M92 30 V58 L77 73" stroke="c" stroke-width="6" fill="none" stroke-linecap="round" stroke-linejoin="round"/><rect x="70" y="70" width="13" height="9" rx="2.5" transform="rotate(-45 76.5 74.5)" fill="c"/>
<!-- LivePlayer, sotto i 60 px -->
<circle cx="50" cy="66" r="28" fill="none" stroke="c" stroke-width="9"/><circle cx="50" cy="66" r="7" fill="c"/><circle cx="91" cy="29" r="10" fill="c"/><path d="M91 29 V58 L76 73" stroke="c" stroke-width="9" fill="none" stroke-linecap="round" stroke-linejoin="round"/>
<!-- LiveBot -->
<rect x="30" y="40" width="60" height="48" rx="17" fill="none" stroke="c" stroke-width="6"/><circle cx="48" cy="63" r="5.5" fill="c"/><circle cx="72" cy="63" r="5.5" fill="c"/><path d="M60 40 V28" stroke="c" stroke-width="6" stroke-linecap="round"/><circle cx="60" cy="25" r="5" fill="c"/>
<!-- LiveFitness (BG = colore del fondo, #181818 sulla sfumatura, #0E0E0E su fondo pieno) -->
<path fill-rule="evenodd" d="M37.5 49.2 V38.5 A17.6 17.6 0 0 1 55.1 20.9 H64.9 A17.6 17.6 0 0 1 82.5 38.5 V49.2 Z M45 49.2 V38.4 A10 10 0 0 1 55 28.4 H65 A10 10 0 0 1 75 38.4 V49.2 Z" fill="c"/><circle cx="60" cy="69.1" r="29.3" fill="c"/><rect x="29" y="70.3" width="62" height="5.2" fill="BG"/>
```

### Icone dentro le app: il modello di LivePlayer
Il riferimento è `app/lib/widgets/lp_icons.dart`. Ogni icona:
- è costruita sull'**oggetto dell'app**:
  - LivePlayer: il disco;
  - LiveFitness: la piastra del bilanciere e il kettlebell;
  - LiveBot: il fumetto quadrato;
- è **piena**, con parti ritagliate al posto dei contorni e linee sottili da 1.8 solo per i dettagli;
- ha **un solo dettaglio nel colore del prodotto**, al centro, come l'etichetta rossa del disco: mozzo verde per LiveFitness, puntino blu per LiveBot;
- sta su una griglia 24×24;
- quando è inattiva è tutta in grigio.

Le icone Material *outlined* si usano solo per le azioni di servizio (chiudi, aggiorna, menu, freccia), in colore neutro, in tutte le app. In LivePlayer le icone principali (navigazione, player, like, download) sono le `LpIcon`: non vanno sostituite né ricolorate.

## 5. Colore

| Nome | Hex | Uso |
|---|---|---|
| Bianco | `#FFFFFF` | Fondo app chiare |
| Carta | `#F3F3F3` | Card, campi, bolle dell'utente |
| Grigio | `#6E6E6E` | Testo secondario, icone inattive |
| Nero | `#0E0E0E` | Testo, logo, bottoni neutri |
| Notte | `#121212` | Fondo LivePlayer e icone |
| Rosso Ossido pieno / chiaro | `#821D1D` / `#D0574F` | LivePlayer |
| Blu Cobalto pieno / chiaro | `#2346D6` / `#6E8BFF` | LiveBot |
| Verde Smeraldo pieno / chiaro | `#0F8A4F` / `#34D67F` | LiveFitness |
| Smeraldo scuro | `#0C7A45` | Testo verde e bottoni LiveFitness con testo sotto i 19 px |

- Interfaccia: **LiveBot e LiveFitness chiare, LivePlayer scura.**
- Il colore *pieno* serve per bottoni, superfici e tab attiva su chiaro. Il colore *chiaro* serve per i glifi delle icone e i dettagli su scuro.
- Un solo colore di prodotto per schermata; il resto in neutri. Mai mescolare i colori di due prodotti, mai sfumature tra loro.
- **Unica eccezione: Bruno.** Come Duo, quando la giornata resta ferma passa dal verde al giallo, all'arancio e al rosso `#C11B15` (più acceso del Rosso Ossido di LivePlayer). Vale solo per Bruno e per le barre del widget che lo accompagnano.
- Il verde di stato `#4CAF50` di LivePlayer resta solo per "completato".
- Contrasti:

  | Coppia | Rapporto | Esito |
  |---|---|---|
  | bianco su `#2346D6` | 7.2 | ok |
  | bianco su `#821D1D` | 9.8 | ok |
  | bianco su `#0F8A4F` | 4.4 | solo testo ≥ 19 px in grassetto |
  | bianco su `#0C7A45` | 5.4 | ok |
  | `#D0574F` su `#121212` | 4.6 | ok |
  | `#6E6E6E` su bianco | 5.1 | ok |
  | `#6E6E6E` su `#F3F3F3` | 4.6 | ok |

## 6. Tipografia

- **Manrope** per tutto: pesi 500, 700, 800.
- Scala (punti iOS):
  - Titolo grande 34/800
  - Titolo 28/800
  - Sottotitolo 22/700
  - Testo 17/500
  - Secondario 15/500
  - Nota 13/700
- Interlinea 1.2 nei titoli, 1.5 nei testi. Il maiuscolo solo per note brevi, mai nei titoli. Numeri sempre in cifre.
- **Eccezione LivePlayer:** tiene Syne 700 (titoli), Space Mono (etichette e dati tecnici) e Anton (solo poster di Notes e copertine). Questi tre font non si usano in nessun'altra app.

## 7. Forma e barra

**Netto. Tondo solo dove l'oggetto è tondo.** Come in LivePlayer (`RoundedRectangleBorder()` senza raggio), card, bottoni, campi, fogli, bolle della chat e tab hanno raggio 0. Niente pillole.

Sono tondi solo il disco, la piastra, gli avatar e Bruno. Il puntino del logo è quadrato. Il riquadro dell'icona dell'app è l'unica forma arrotondata imposta da fuori: la maschera è di iOS.

L'elemento comune a tutte le app è **la barra**: una linea piena con le estremità dritte, senza raggio. Si usa così:
- sotto i titoli: 48 px × 6 px, allineato a sinistra, mai a tutta larghezza;
- tab o riga attiva: 6 px;
- barre di avanzamento: 8 px;
- messaggi di Jarvis: bordo sinistro di 5 px in `#2346D6`.

Colore: nero (o bianco su scuro) nel masterbrand, il colore del prodotto dentro le app.

## 8. Tono di voce

**Regola madre: la personalità sta nei personaggi, non nelle app.**

### Le app: asciutte e neutre
- Prima il fatto, poi l'azione.
- Mai "io": "Nuovo tentativo tra poco", non "riprovo tra poco".
- Bottoni con un verbo: "Riprova", "Importa", "Crea scheda". Mai "OK" se si può dire cosa succede.
- Niente esclamativi né emoji. L'unica eccezione per gli esclamativi è Bruno.
- Numeri in cifre: "3 brani", "45 min".
- Una parola per ogni cosa: se è "coda", è sempre "alla coda".
- I puntini di sospensione solo per gli stati in corso ("Sincronizzo…"), mai nelle frasi che chiedono di fare qualcosa.

Esempi da LivePlayer:
- "La tua libreria è silenziosa." diventa "Nessun brano in libreria."
- "Aggiungi musica…" diventa "Importa file audio o cerca online."
- "YouTube ha rallentato il server: riprovo tra poco." diventa "Troppe richieste a YouTube. Nuovo tentativo tra poco."

Eccezione: **Notes** (prima "Wrapped"), il racconto annuale di LivePlayer. È contenuto editoriale: lì il tono può essere caldo. Si scrive sempre con l'anno: "Notes 2026", "LIVEPLAYER NOTES 2026".

### Jarvis (solo dentro LiveBot): il maggiordomo
- Dà del Lei. "Signore" al massimo una volta per conversazione.
- Una formula di cortesia per frase.
- Propone, non chiede a vuoto: "Propongo domani alle 11. Procedo?"
- Si scusa una volta sola, insieme alla soluzione.
- Conferme brevissime: "Provvedo." "Fatto." "Inviata."
- Ironia per understatement: "La riunione delle 9 è stata spostata per la terza volta. Mi permetto di segnarla come indicativa."
- Mai esclamativi, mai emoji.

### La crew (agenti di sviluppo)
- Tra loro e con l'utente parlano in italiano. Codice, commit e titoli delle PR in inglese (es. `fix(queue): keep shuffle order stable across skips`).
- **Mira (PM):** concisa, decide, parla per priorità e scadenze, chiude i giri.
- **Otto (engineer):** preciso, poche parole, molti numeri. Dice cosa ha fatto, non cosa farà.
- **Vera (reviewer):** diretta e onesta, mai cattiva. Cita la riga, dice cosa cambiare e quando approva.

## 9. Bruno, la mascotte di LiveFitness

- È un kettlebell con la faccia, nel Verde Smeraldo.
- Stile volumetrico:
  - corpo pieno con sfumature (radiale `#9BF7C6` → `#34D67F` → `#118048`), riflesso e ombra a terra;
  - nessun contorno nero;
  - occhi grandi con i riflessi;
  - braccine e piedi.
- Pose: esulta (braccia in alto, stelline `#FFD23F`), felice (saluta), deluso (braccia giù), offeso (braccia conserte, palpebre a metà), esausto (rosso, palpebre pesanti, una lacrima, una goccia di sudore, tutto dentro la sagoma). Bruno non si arrabbia mai: come Duo, si intristisce e si sfinisce.
- È l'unico personaggio che può usare il **punto esclamativo**. Emoji: zero anche per lui.
- Ha due facce: festeggia quando l'utente si allena, fa il dramma quando salta.
- **Una sola voce: Duolingo vero**, per tutti. Montagne russe: festa esagerata quando l'utente si allena, dramma quando salta. Non ci sono livelli di tono né un'impostazione per abbassarlo (decisione di Luca, 15 dicembre 2026).
- Cambia il momento, non la voce: posa e colore di Bruno seguono lo stato della giornata.
  - Colore: verde a giornata fatta, poi giallo, arancio e rosso finché la giornata resta ferma; fermo da giorni è rosso, triste e sfinito (palpebre pesanti, lacrima), mai arrabbiato. Torna verde appena l'utente si muove.
  - Soglie: verde fino alle 16; dalle 16 il verde ingiallisce; giallo alle 20 (notifica, raggi fermi, posa deluso); arancio al primo giorno fermo; rosso pieno `#C11B15` e posa esausto al terzo; al quarto l'isola si nasconde. Con una giornata fatta torna verde di colpo, con la festa più grande ("Bentornato").
  - Nella home la scena dietro Bruno prende il suo colore. Il numero dei giorni resta bianco e non scende; bottoni e attività restano verdi. Il congelamento salva moltiplicatore e isola, non l'umore.
  - Festa (giornata fatta): "7 GIORNI DI FILA! Sono fierissimo di te!"
  - Spinta (giornata in corso): "Ancora 2.200 passi e la giornata è nostra!"
  - Promemoria (ore 20, giornata ferma): "Mancano 2.200 passi e la serie di 6 giorni trema! Non lasciarmi solo!"
  - Dramma (fermo da giorni): "Tre giorni senza allenamento. Sono sfinito. Torna, ti prego!"
- **Limiti:** mai sul corpo (peso, aspetto, calorie, "ti stai lasciando andare"); zero emoji, anche nella festa.

## 10. L'isola e le piastre (LiveFitness)

Ogni giornata di allenamento fa crescere un'isola isometrica e dà **piastre**, la moneta di LiveFitness. Lo spazio cresce con i giorni; le piastre decidono cosa costruirci.

Tre regole fisse:
- **Si guadagnano solo allenandosi.** Le piastre non si comprano con soldi veri e non si vendono.
- **Il passato non si perde.** Il totale dei giorni non scende mai. Spostare o riporre un pezzo non costa e non rimborsa.
- **Si sa sempre quanto.** Paga, prezzi e contenuto possibile dei forzieri sono scritti.

### Quanto si guadagna

- Una giornata vale `round(10 × moltiplicatore)` piastre.
- Moltiplicatore per giorni di fila: ×1 da 0 a 2, ×1,5 da 3, ×2 da 7, ×3 da 30.
- Un giorno saltato fa scendere di un gradino, all'inizio di quello sotto (0, 0, 3, 7). Mai a zero.
- Congelamento: uno ogni 7 giorni di allenamento, al massimo 2, non si compra. Tiene il gradino e l'isola.
- Traguardi: +50 piastre ogni 10 giorni, +300 a ogni centinaio, +1000 al giorno 1000.
- Forzieri: nei giorni che finiscono per 5. Da 10 a 40 piastre, oppure una decorazione con 1 probabilità su 4. Il contenuto possibile è scritto sul forziere.
- Dopo 4 giorni senza attività l'isola non si vede finché non torni ad allenarti.

### Il momento della ricompensa

Come Duolingo: una schermata alla volta, solo **Continua**, niente "Salta" ("Più tardi" solo per il nome dell'isola).
1. Giornata rilevata: Bruno e il numero.
2. Piastre del giorno, animate: 10, poi × il moltiplicatore che cade nel riquadro verde con il motivo, poi = il totale. Si mostra anche con ×1.
3. Forziere, se c'è.
4. Traguardo, se c'è: bonus e meraviglia nuova in negozio.
5. Isola: se la meraviglia sbloccata è alla portata, si apre il negozio sulle meraviglie.

Con "riduci movimento" le animazioni si spengono e si vede lo stato finale.

### Il negozio

| Tipo | Pezzi e prezzi (piastre) |
|---|---|
| Decorazioni | Cespuglio 3, Coni 3, Albero 4, Cartello dei km 4, Aiuola 5, Bandiera 5, Vasi di fiori 5, Borraccia gigante 5, Panchina 6, Palma 6, Bici 7, Sacco da boxe 7, Panca 7, Lampione 8, Manubrio 8, Kettlebell gigante 9, Rastrelliera 9 |
| Case | Casa kettlebell 10, Casa kettlebell bianca 10, Case a schiera 15, Casa con terrazza 20, Casa a cubo 25, Villa doppio kettlebell 35 |
| Stili dell'isola | Smeraldo 0, Sabbia 120, Notte 150, Neve 150 |

Meraviglie (si sbloccano per giorno, si comprano con le piastre):

| Giorno | Meraviglia | Lotti | Prezzo |
|---|---|---|---|
| 10 | Torre di piastre | 1 | 60 |
| 20 | Palestra | 2×2 | 120 |
| 30 | Statua di Bruno | 1 | 80 |
| 40 | Fontana del kettlebell | 2×2 | 120 |
| 50 | Arco del bilanciere | 2×2 | 120 |
| 60 | Faro di piastre | 1 | 90 |
| 70 | Mulino a manubri | 2×2 | 150 |
| 80 | Ruota panoramica | 2×2 | 180 |
| 90 | Arena | 2×2 | 200 |
| 100 | Castello | 3×3 | 500 |
| 150 | Velodromo | 2×2 | 250 |
| 200 | Piramide di piastre | 2×2 | 300 |
| 300 | Tempio della costanza | 2×2 | 350 |
| 360 | Grattacielo | 1 | 360 |
| 400 | Piscina olimpica | 2×2 | 380 |
| 500 | Giardino di siepi | 2×2 | 450 |
| 600 | Stadio | 2×2 | 520 |
| 750 | Parete di arrampicata | 2×2 | 560 |
| 900 | Osservatorio | 2×2 | 650 |
| 1000 | Colosso di Bruno | 5×5 | 3000 |

Altre azioni: **Sposta** trascina un pezzo (se non ci sta, torna al suo posto); **Riponi** lo mette nel magazzino, da dove si rimette gratis. Niente classifiche: gli **amici** si visitano, e a chi si è fermato si chiede di tornare.

### Come si disegna un pezzo nuovo

- Isometrico 2:1. Un lotto è un rombo di 56 × 28 px; una meraviglia occupa 2×2 o 3×3 lotti.
- Volumi pieni a tre facce (sopra la più chiara, sinistra media, destra scura), niente contorni, ombra a terra `#0E3B24` al 20–30%.
- L'architettura è fatta di attrezzi: kettlebell, piastre, bilancieri, manubri, borracce. Si riconosce a 40 px.
- Colori: nero `#0E0E0E` `#1E1E1E` `#3A3A3A`, bianco e grigi, Smeraldo `#34D67F` `#18A158` `#0F7A42`. Giallo `#FFD23F` solo per luci e stelline. Un dettaglio verde per pezzo.
- Movimento solo dove ha senso (pale, ruote, acqua, luci), sempre spento con "riduci movimento".

## 11. Checklist "È Live?"

1. Restituisce all'utente qualcosa che oggi è in mano a una piattaforma?
2. Si capisce di che app è dal colore, senza leggere il nome?
3. C'è un solo colore di prodotto, e il resto è neutro?
4. Font solo Manrope (LivePlayer: più Syne, Space Mono, Anton)?
5. Angoli vivi ovunque, e tondo solo dove l'oggetto è tondo?
6. Icone piene, costruite sull'oggetto dell'app, con un solo dettaglio nel colore del prodotto?
7. Testi: prima il fatto, poi l'azione, senza "io", esclamativi ed emoji?
8. Se parla un personaggio, si riconosce in tre righe?
9. Niente pallino rosso che pulsa, niente "LIVE" in maiuscolo, niente scintille da AI?
