# Ossidiana Minimal · frontend #37

## Confronto visivo

Widget Flutter, 402 × 874 punti logici, Inter, tema scuro. I valori sono fixture di test del repository. Il fondo uniforme sostituisce la superficie nativa solo nel test. I render isolano la scheda o il pannello, senza il resto della navigazione. Non dimostrano la resa dei tile, la proiezione nativa del marker o il comportamento di iOS. Le scritte DEMO riguardano il server simulato dei test dev.

| Stato | main d15e2de | Branch |
|---|---|---|
| Fonti | Controllo nativo fuori dal render Flutter | ![Fonti](new-sources.png) |
| Attesa GPS, libera | ![GPS prima](old-gps.png) | ![GPS dopo](new-gps.png) |
| Radar | ![Radar prima](old-radar.png) | ![Radar dopo](new-radar.png) |
| Previsione e limiti | ![Meteo prima](old-meteo.png) | ![Meteo dopo](new-meteo.png) |
| Apertura | ![Scheda prima](old-card.png) | ![Scheda dopo](new-card.png) |
| Trascinamento | ![Prima](old-drag.png) | ![Dopo](new-drag.png) |
| Dettagli | Grafico e tappe riuniti nel blocco espandibile | ![Dettagli dopo lo scroll](new-details.png) |

### Riproduzione e geometria

Su main, aprire la scheda con la fixture tour_detail_answer, espandere Profilo e tappe, portare il pannello al 92% e trascinare verso destra. Nel test, senza dock, il callback ha ricevuto LatLng(44.036827, 10.329429) ma sono rimasti 69,92 punti per la mappa. Ora il profilo precede il meteo. Se il pannello è più alto, torna al 56% dello spazio sopra la barra. Nello stesso test rimangono 384,56 punti. La selezione resta sul campione reale più vicino. La quota massima del profilo non implica il raggiungimento di una vetta.

La mappa riceve l'ingombro del pannello. Dopo il layout, il controller proietta il campione e applica solo lo spostamento necessario in pixel logici. Il test copre il rettangolo utile e lo spostamento calcolato. Verificare su device anche il radar aperto, i bordi dell'area geografica e le animazioni della camera.

Per i crediti, il plugin 0.28.1 espone attributionEnabled su iOS, Android e web. Il controllo sostitutivo lascia i metadati dello stile intatti. Riferimenti per [OSM](https://osmfoundation.org/wiki/Licence/Attribution_Guidelines), [OpenMapTiles](https://github.com/openmaptiles/openmaptiles/blob/master/LICENSE.md), [TINITALY](https://doi.org/10.13127/tinitaly/1.1), [Native](https://github.com/maplibre/maplibre-native/blob/main/LICENSE.md) e [GL JS](https://github.com/maplibre/maplibre-gl-js/blob/main/LICENSE.txt). La legenda usa from_mm_h, color e opacity della risposta.

## Confronto orario #43 · V1

- Solo sulla pagina Meteo prima della partenza. La previsione di base rimane quella per partenza adesso. Il confronto non modifica gli orari delle card sottostanti. In registrazione rimane l'aggiornamento locale ogni 15 minuti.
- Orario locale del dispositivo, come il resto dell'app. Prima mezz'ora intera almeno cinque minuti nel futuro. Al massimo quattro partenze successive a distanza di 30 minuti. Il percorso e il margine devono finire prima della mezzanotte locale. Nessuna ipotesi su luce o apertura dei sentieri.
- Per ogni partenza si valutano due passaggi sull'intero profilo, puntuale e ritardato di 30 minuti. Il secondo coincide con il primo della partenza successiva. Massimo cinque POST aggiuntive in serie, oltre alla richiesta iniziale, rispetto alle 300 richieste API/min per IP nella configurazione gateway consultata. Un solo Future per scheda, itinerario e fetched_at, riusato per cinque minuti. Chiusura e cambio di itinerario annullano il lavoro pendente. Nessuna richiesta dal gesto, nessuna interrogazione diretta ai fornitori.
- rainRequest invia profilo, lunghezza e minuti reali con pace 1. Il ritorno deve essere presente nel profilo di anelli e A/R, con estremi coincidenti. Questo controllo prudenziale può escludere un anello con coordinate finali leggermente diverse. Per una tratta lineare si valuta solo la traccia fornita. Il servizio arrotonda duration_min ai cinque minuti e le distanze al metro. Controlliamo anche gli istanti iniziale e finale, con un secondo di tolleranza alla fine, e tutti i campioni ogni 500 m più il termine.
- Il margine simula un ritardo uniforme. Non stima soste individuali. Il profilo orario del servizio non permette di escludere fenomeni tra i campioni. Se una verifica fallisce, anche sull'ultimo margine, la V1 rinuncia all'intero confronto. Servono almeno due partenze, stesso run, valori completi, allerte verificate e copertura fino all'arrivo. Errori di rete, DEMO, stale, oltre orizzonte o dati incompleti non producono raccomandazioni.
- Qualunque allerta restituita dal servizio resta visibile e blocca una proposta. Per ciascuna coppia di risposte, temporali o pioggia probabile (likelyPct = 50%) in qualunque tratto escludono l'orario. Tra i rimanenti si minimizzano nell'ordine la probabilità massima e i mm orari massimi, poi si sceglie la prima partenza. Non si sommano mm della stessa ora. Nessuna interpolazione delle fasce tra partenze.
- Il risultato riguarda soltanto precipitazioni, temporali e allerte. Non valuta vento, neve, ghiaccio, visibilità, terreno, luce o altri pericoli. Restano necessari i bollettini ufficiali, le verifiche sul posto e il giudizio del camminatore o della guida. #42 e aret-app/aret-backend#108 restano fuori ambito. #43 rimane aperta per la valutazione completa.

## Verifiche manuali da completare

1. Con Xcode e runtime disponibili, eseguire `xcrun simctl list devices available`. Avviare iPhone 18 Pro e poi il simulatore più piccolo disponibile. Eseguire `flutter run -d <UDID> --dart-define-from-file=config/dev.json` per ciascuno. Accedere con un account di test.
2. Provare A/R, anello, sola andata e un tour vicino a una vetta. Toccare e scorrere tra gli estremi anche dal pannello espanso. Controllare continuità del marker con mappa traslata, nessun cambio zoom, persistenza al rilascio, scroll verticale, tappe e GPX.
3. Provare Fonti e i link con e senza radar, timeline e Play/Pausa. Confrontare legenda e risposta. Verificare VoiceOver, TalkBack, IT/EN, palette, 200%, tablet e web. In Meteo contare al massimo cinque POST aggiuntive e nessuna durante il gesto.
4. Su iPhone fisico seguire [la prova GPS](../free-recording-ios.md). Verificare attesa, primi fix, quota mancante, registrazione libera e su percorso, schermo bloccato, offline, annullamento della fine, ripresa, nome, salvataggio e consenso. I dati pianificati sono tenuti in memoria quando si avvia dalla scheda. Dopo un riavvio il recorder può fornire solo titolo e riferimento.
