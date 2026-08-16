# Doc Organizer

Scanner di documenti in Flutter, destinazione **Android**: acquisisce le pagine con
rilevamento dei bordi tramite IA, le riordina in un progetto e le esporta in un
unico PDF A4 verticale pronto per la stampa.

## Funzionalita'

| Requisito | Dove |
| --- | --- |
| Progetto contenitore con titolo | [projects_page.dart](lib/ui/projects_page.dart), [project_repository.dart](lib/services/project_repository.dart) |
| Rilevamento bordi IA, ritaglio, correzione prospettiva | [scanner_service.dart](lib/services/scanner_service.dart) (ML Kit Document Scanner) |
| Filtri B/N, grigi, migliora, nitidezza | [image_processor.dart](lib/services/image_processor.dart), [page_editor_page.dart](lib/ui/page_editor_page.dart) |
| Ordinamento drag&drop | [project_detail_page.dart](lib/ui/project_detail_page.dart) |
| PDF unico A4 verticale + stampa | [pdf_service.dart](lib/services/pdf_service.dart), [pdf_preview_page.dart](lib/ui/pdf_preview_page.dart) |
| Rotazione automatica delle pagine orizzontali | `PageImageLayout` in [pdf_service.dart](lib/services/pdf_service.dart) |
| OCR e PDF ricercabile | [ocr_service.dart](lib/services/ocr_service.dart), [pdf_service.dart](lib/services/pdf_service.dart) |
| Estrazione di codici a barre e QR su pagina dedicata | [barcode_service.dart](lib/services/barcode_service.dart), `_createBarcodePage` in [projects_controller.dart](lib/state/projects_controller.dart) |

## Architettura

```
UI (Material 3)  ->  ProjectsController (ChangeNotifier, provider)
                          |-- ProjectRepository   file system + project.json
                          |-- ScannerService      ML Kit Document Scanner
                          |-- ImageProcessor      filtri, in isolate (compute)
                          |-- OcrService          ML Kit Text Recognition
                          |-- BarcodeService      ML Kit Barcode Scanning
                          |-- PdfService          package:pdf, in isolate
```

Un progetto per cartella, nessun database:

```
<documenti app>/projects/<idProgetto>/project.json                metadati + testo OCR
<documenti app>/projects/<idProgetto>/pages/<idPagina>_orig.jpg   originale intatto
<documenti app>/projects/<idProgetto>/pages/<idPagina>_v<n>.jpg   versione filtrata
<documenti app>/exports/<titolo>_<data>.pdf
```

Scelte che vale la pena conoscere prima di modificare il codice:

- **L'originale non viene mai toccato.** Ogni cambio di filtro/rotazione rigenera il
  file derivato ripartendo dall'originale, quindi i filtri non si sommano e sono
  tutti reversibili.
- **Il nome del file derivato contiene un numero di versione** (`_v3.jpg`): un nome
  nuovo aggira la cache immagini di Flutter, che altrimenti continuerebbe a
  mostrare la versione precedente dello stesso percorso.
- **Il filtro B/N usa una soglia locale** ricavata riducendo il grigio di 8x e
  riportandolo a dimensione piena: stesso effetto di una grande finestra di media
  ma con una frazione della memoria di un'immagine integrale a piena risoluzione.
- **Ogni immagine viene portata a tre canali** prima dei filtri, e anche il
  bianco e nero esce a tre canali. Su un pixel a un canale i getter `g` e `b` di
  `package:image` valgono zero, e il codificatore JPEG li legge comunque tutti e
  tre: il risultato sarebbe un'immagine rossa e nera. Vale sia per il B/N che per
  le sorgenti monocromatiche (un PNG in grigi scelto dalla galleria).
- **Lato lungo massimo 2600 px** (~220 dpi su A4): compromesso tra qualita' di
  stampa, memoria e peso del PDF. Si cambia in `ImageProcessor.maxLongSide`.
- Le immagini sono JPEG e vengono incorporate nel PDF senza ricodifica.

### Rotazione automatica

Una pagina orizzontale su un foglio verticale, adattata senza ruotare, usa circa
la meta' del foglio. `PageImageLayout.fit` la ruota di 90° quando l'immagine e'
orizzontale e l'area di destinazione e' verticale: il foglio resta A4 verticale
(stesso `MediaBox` per tutte le pagine, come richiesto per la stampa) ed e' il
contenuto a girare. La si disattiva con `PdfRequest.rotateLandscape`.

Immagine e livello di testo stanno nello stesso `Stack` in coordinate
dell'immagine, e la rotazione si applica una volta sola all'insieme: il testo
resta allineato senza mappare i riquadri attraverso la trasformazione.

### OCR

- Il riconoscimento gira su ML Kit Text Recognition (on-device, offline) e parte
  automaticamente al termine di ogni acquisizione, con avanzamento visibile.
- Le coordinate delle righe sono **normalizzate 0..1** sull'immagine elaborata e
  vivono in `project.json`, cosi' la generazione del PDF - che avviene in un
  isolate, senza canali di piattaforma - non deve rifare l'OCR.
- Il testo viene disegnato **invisibile** (operatore PDF `3 Tr`) sopra la riga
  corrispondente, deformato con `BoxFit.fill` per coprire esattamente il
  riquadro: la scansione non cambia aspetto, ma diventa ricercabile e
  selezionabile.
- Ruotare una pagina invalida la geometria dei riquadri, quindi dopo ogni
  rielaborazione l'OCR viene rifatto.
- I font base del PDF (Helvetica) coprono solo Latin-1 - tutte le accentate
  italiane ci sono - e i caratteri fuori intervallo diventano spazi. Per alfabeti
  non latini servirebbe incorporare un TTF.
- Se ML Kit non e' disponibile la pagina resta senza livello di testo invece di
  far fallire l'acquisizione; il menu del progetto ha
  *Riconosci testo mancante* per ritentare.

### Codici a barre e QR

Su una prenotazione o un biglietto il codice e' la parte che serve davvero, ma
sulla scansione a pagina intera resta piccolo. Dopo ogni acquisizione i codici
rilevati vengono proposti, e accettando diventano pagine dedicate del PDF.

- **Una pagina estratta e' una `ScanPage` come le altre**, con `kind`
  `PageKind.barcode`: si riordina, si filtra e si elimina con gli stessi
  strumenti, e nel PDF occupa naturalmente una pagina propria. Nessun percorso
  separato da mantenere.
- Viene inserita **subito dopo la pagina di origine**, cosi' il codice resta
  accanto al documento a cui appartiene.
- Il ritaglio parte dal file **elaborato**, lo stesso su cui il codice e' stato
  rilevato: i riquadri sono in quelle coordinate e non serve rimappare rotazione
  e ridimensionamento.
- Attorno al codice si lascia un margine dell'8% (la *quiet zone*): un ritaglio
  al filo dei moduli spesso non si legge.
- I ritagli piccoli vengono ingranditi a **fattore intero con interpolazione
  nearest**: non aggiunge dettaglio, ma non sfuma i bordi dei moduli come farebbe
  un'interpolazione lineare. Stessa ragione per la qualita' JPEG a 95 e per
  l'assenza di filtri su queste pagine.
- Nel PDF la pagina del codice occupa il **60%** dell'area utile e non viene
  ruotata: un QR alto venti centimetri non serve a nessuno, e un codice va letto
  nel verso in cui e' stampato.
- Il contenuto decodificato diventa testo invisibile sulla pagina del codice: il
  codice di prenotazione si puo' cercare nel PDF anche se e' stampato solo come
  simbolo.
- Sulle pagine di tipo `barcode` il rilevamento non viene rieseguito, altrimenti
  ogni ritaglio proporrebbe di ritagliare se stesso. Dopo una rotazione i codici
  vengono ricercati di nuovo ma quelli gia' estratti restano marcati, cosi' non
  vengono riproposti.
- Il rilevamento gira **solo sulle pagine appena acquisite**. Le pagine piu'
  vecchie non hanno alcun dato sui codici: si analizzano con *Cerca codici nelle
  pagine* nel menu del progetto.

### Quando OCR o rilevamento non funzionano

Sono passaggi "best effort": un errore non fa fallire l'acquisizione. Ma non
devono essere silenziosi, altrimenti l'utente resta davanti a una pagina senza
testo e senza codici senza sapere perche'. L'errore finisce in
`ProjectsController.lastServiceError`, viene mostrato in un messaggio e stampato
nei log con il prefisso `[doc_organizer]`:

```bash
flutter run
```

Se il rilevamento non trova nulla, in ordine: verificare che l'app in esecuzione
sia stata ricompilata dopo l'aggiunta della funzionalita', poi usare *Cerca
codici nelle pagine* su un progetto esistente e leggere il messaggio.

## Requisiti

- Flutter 3.41+ / Dart 3.11+
- `minSdk 24`, richiesto da ML Kit Document Scanner
- Google Play Services sul dispositivo. Il modulo di scansione viene scaricato al
  primo utilizzo; senza GMS il plugin ricade sul proprio scanner interno, con
  rilevamento bordi meno accurato.
- I modelli di riconoscimento testo e codici sono inclusi nell'APK
  (`com.google.mlkit:text-recognition`, `com.google.mlkit:barcode-scanning`),
  quindi OCR e rilevamento codici funzionano anche senza rete.

## Icona

L'icona nasce da `docorganizer.jpg`, che e' un'immagine panoramica con il disegno
piccolo al centro: usata cosi' com'e' darebbe un'icona quasi vuota. La catena e'
in due passaggi ripetibili.

```bash
dart run tool/make_icons.dart
```

[make_icons.dart](tool/make_icons.dart) trova il soggetto e produce le due
sorgenti che Android richiede: `assets/icon/icon.png` (soggetto sul proprio fondo)
e `assets/icon/icon_foreground.png` (solo soggetto su trasparenza, per l'adaptive
icon). Il colore di fondo e' campionato dall'immagine, cosi' le due varianti
combaciano.

Due cose meritano attenzione, perche' entrambe hanno prodotto un risultato
sbagliato al primo tentativo:

- **Lo scontorno non puo' essere per colore.** Il disegno contiene lo stesso
  azzurro chiaro del fondo (fogli, lettere, bordi in luce) e una soglia sulla
  distanza dal colore di fondo li bucava. La distanza serve solo a trovare il
  contorno: si tengono le macchie interne e grandi, si riempiono i buchi con un
  riempimento a partire dal bordo dell'immagine, e dentro quel contorno tutto
  resta opaco.
- **Il vincolo della maschera e' sulla diagonale.** Con maschera circolare il
  cerchio visibile ha diametro 72 su 108 unita' di tela, e un soggetto quasi
  quadrato ci sta solo se la sua diagonale ci sta. Contando anche l'inset del 16%
  che `flutter_launcher_icons` applica al foreground, il soggetto occupa il 70%
  del proprio riquadro.

```bash
dart run tool/preview_icon.dart
```

Compone l'anteprima in `build/icon_preview/` come farebbe il sistema, con e senza
maschera circolare: e' il modo di verificare la scala senza installare l'app.

```bash
dart run flutter_launcher_icons
```

Genera i mipmap, il `drawable` del foreground, `colors.xml` e
`mipmap-anydpi-v26/ic_launcher.xml`. La configurazione sta in
[pubspec.yaml](pubspec.yaml).

## Comandi

```bash
flutter test
```

```bash
flutter analyze
```

```bash
flutter build apk --release
```

La build release passa da R8, che si interrompe su classi mancanti: il plugin di
riconoscimento testo sa costruire riconoscitori per cinese, devanagari, giapponese
e coreano, ma quelle librerie sono dipendenze separate che l'app non include
(usa solo l'alfabeto latino). Le regole che zittiscono l'avviso stanno in
[proguard-rules.pro](android/app/proguard-rules.pro), collegate dal blocco
`release` di [build.gradle.kts](android/app/build.gradle.kts).

L'APK universale contiene tre ABI piu' i modelli ML Kit, quindi e' grande. Per un
solo dispositivo conviene la versione per architettura:

```bash
flutter build apk --release --split-per-abi
```

La firma e' ancora quella di debug, ereditata dal template di Flutter: va bene per
installare sul proprio telefono, non per distribuire.

## Possibili estensioni

- Editor di ritaglio manuale con maniglie, per correggere un rilevamento sbagliato.
- Livello di testo per parola invece che per riga: selezione piu' precisa, al
  prezzo di un `project.json` piu' grande.
- Font TTF incorporato per l'OCR di alfabeti non latini.
- Scelta della lingua di riconoscimento (`MlKitOcrService.script`) dalle
  impostazioni.
