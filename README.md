# Foldoki Image

(progetto «smgphoto»)

Fotoritocco essenziale per Mac (macOS 14 Sonoma o successivo), con intelligenza artificiale integrata.
Solo gli strumenti principali, livelli come in Photoshop ed esportazione RGB e CMYK.
Il formato nativo si chiama **.smgphoto**.

## Scaricare l'app già pronta

1. Apri la scheda **Actions** del repository e scegli l'ultima esecuzione verde «Compila SMGPhoto per macOS».
2. Link diretto: https://github.com/Mardok1982/smgphoto/raw/download/Foldoki-Image-macOS.zip
3. Scompatta e sposta `Foldoki Image.app` in Applicazioni.
4. La prima volta: clic destro sull'app ▸ **Apri** ▸ **Apri** (l'app non è firmata da uno sviluppatore Apple registrato).
   Se macOS dice che è danneggiata, apri il Terminale e scrivi: `xattr -cr /Applications/SMGPhoto.app`

## Compilarla da soli

Con Xcode 16 o successivo: apri la cartella del progetto (`Package.swift`) in Xcode e premi ▶︎.
Per creare `SMGPhoto.app`: `bash scripts/build_app.sh` (il risultato è in `build/`).

## Cosa c'è

**Livelli**: nuovo, duplica, elimina, riordina (anche trascinando), unisci sotto, unisci tutto, blocca, nascondi,
opacità, 16 metodi di fusione, maschere di livello, livelli di testo modificabili.

**Strumenti**: Sposta (V), Selezione rettangolare (M) ed ellittica (O), Lazo (L), Selezione soggetto AI (W),
Pennello (B), Pennello maschera (Q), Gomma (E), Sfumatura (G), Secchiello (K), Contagocce (I), Testo (T), Taglierina (C), Mano (H), Zoom (Z).
Selezioni con aggiungi (⇧), sottrai (⌥), interseca (⇧⌥) e sfumatura del bordo.
Riempimenti: ⌥⌫ primo piano, ⌘⌫ sfondo (selezione o livello); con ⇧ solo l'oggetto, mantenendo la trasparenza.

**Regolazioni** (non distruttive, per livello): esposizione, luminosità, contrasto, alte luci, ombre, gamma,
saturazione, vividezza, temperatura, tinta, tonalità, seppia, bianco e nero, negativo, nitidezza,
riduzione rumore, sfocatura, vignettatura.

**Stili di livello** (come Photoshop, ognuno con il suo metodo di fusione): ombra esterna e interna, bagliore esterno
e interno, smusso ed effetto rilievo, sovrapposizione colore e sfumatura, traccia esterna/interna/al centro, più
alcuni stili predefiniti (Neon, Adesivo, Oro…).

**Testo**: clic per una riga, trascina per un'area di testo che va a capo; si scrive direttamente sull'immagine,
le maniglie ridimensionano l'area; allineamento a sinistra, centro, destra e giustificato, interlinea, spaziatura.

**Gabbia di trasformazione** (strumento Sposta o ⌘T): maniglie per ingrandire/ridurre (proporzionale, ⇧ libero,
⌥ dal centro), rotazione trascinando fuori dagli angoli (⇧ a scatti di 15°), **Prospettiva** e **Distorci**
(o ⌘ su un angolo). Invio applica, Esc annulla.

**Allinea e distribuisci**: a sinistra, centro, destra, alto, metà, basso rispetto al quadro, alla selezione o ai
livelli selezionati (⌘ clic nel pannello Livelli per selezionarne più di uno).

**Immagine**: dimensione immagine, dimensione quadro, rotazioni, riflessioni, ritaglio, trasforma livello (⌘T).

**Esportazione**: PNG, JPEG, TIFF in RGB (sRGB, Display P3, Adobe RGB) oppure in CMYK (JPEG e TIFF) con il profilo
CMYK generico di macOS o con un profilo ICC della tipografia (es. Coated FOGRA39), DPI e intento di rendering.

Non ci sono, di proposito: toppa, timbro clone, pennello correttivo, bacchetta magica e gli altri strumenti
che oggi sono sostituiti dall'AI.

## Intelligenza artificiale

| Funzione | Chi la fa | Costo |
|---|---|---|
| Selezione soggetto, rimozione sfondo | Apple Vision, sul Mac | gratis, anche offline |
| Genera nel web / Apri ChatGPT | il tuo abbonamento, nel browser | nessun costo in più |
| Migliora prompt, analizza immagine, auto-regolazione con «Continua con ChatGPT» | il tuo piano ChatGPT Plus/Pro, senza API key | nessun costo in più (limiti del piano) |
| Upscaling AI (Real-ESRGAN) | sul Mac, con Core ML | gratis, anche offline |
| Genera immagini sul Mac (Stable Diffusion 1.5, Image Playground) | sul Mac | gratis, modello da 1,6 GB scaricato una volta |
| Genera immagine, riempimento generativo, upscaling via ChatGPT | API di OpenAI (GPT Image) | a consumo |

La chiave API di OpenAI (facoltativa) si inserisce in **SMGPhoto ▸ Impostazioni** (⌘,) e restano nel Portachiavi del Mac.
Nelle stesse impostazioni puoi cambiare il nome del modello (predefinito: `gpt-image-2`).

### Continua con ChatGPT (senza API key)
In **Impostazioni** premi «Continua con ChatGPT»: si apre il browser, accedi e consenti a SMGPhoto di usare il tuo piano.
Da quel momento prompt, analisi e auto-regolazione passano dal tuo abbonamento Plus/Pro.
OpenAI in questa modalità **non** consente la generazione/modifica di immagini: per quelle usa «Genera nel web» oppure le API.

### Formati social
**File ▸ Declina per i social…** (⇧⌘K) crea in un colpo le versioni per Instagram, Facebook, X, LinkedIn, YouTube,
TikTok, Pinterest, WhatsApp e Threads: ritaglio intelligente centrato sul soggetto (Apple Vision), oppure immagine
intera con sfondo sfocato o a colore. Esporta tutto in una cartella o apri un formato come nuovo documento da ritoccare.

### Senza API (con l'abbonamento)
- **Genera nel web**: scrivi il prompt nel pannello AI e premi «Genera nel web con il tuo abbonamento».
  Si apre ChatGPT con il prompt già scritto; quando l'immagine è pronta fai clic destro ▸ **Copia immagine**
  e torna in SMGPhoto: l'immagine arriva da sola come nuovo livello.
- **Apri ChatGPT**: copia l'immagine (o la selezione) da modificare; poi incolla il risultato con ⌘V.

## Formato .smgphoto

File unico: intestazione `SMGPHOTO` + versione, manifesto JSON (livelli, posizioni, opacità, fusione,
regolazioni, effetti, testo) e i dati dei livelli e delle maschere in PNG senza perdita, più un'anteprima JPEG.
