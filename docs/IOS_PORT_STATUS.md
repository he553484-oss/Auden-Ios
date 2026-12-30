# Estado del Port iOS — Auden (`ios-port`)

Repositorio fuente: [Yahel0506/Auden](https://github.com/Yahel0506/Auden) (fork de [BitChord](https://github.com/kushagrasinghx/BitChord), **GPL-3.0**).
Animación de letras basada en [am-lyrics](https://github.com/binimum/am-lyrics).

## Resumen por fase

| Fase | Estado | Resumen |
|---|---|---|
| Paso 0 · Decisión técnica | ✅ Hecho | SwiftUI iOS 16+ + GRDB (`docs/IOS_PORT_PLAN.md`) |
| Fase 1 · Base, navegación y tema | ✅ Hecho | Proyecto XcodeGen, CI macOS en verde, tabs, tema Apple Music claro/oscuro, paleta portada, backdrop blur |
| Fase 2 · Streaming YouTube Music | ✅ Hecho | InnerTube API, StreamResolver, búsqueda + sugerencias, Home híbrido, álbumes, artistas, playlists, cuenta WKWebView |
| Fase 3 · Reproductor | ✅ Hecho | AVAudioEngine doble deck, cola 3 niveles, gapless, crossfade, velocidad 0.5-2x, sleep timer, EQ 10 bandas, skip silence, Now Playing + bloqueo + indicador de salida |
| Fase 4 · Biblioteca local | ✅ Hecho | MPMediaLibrary + UIDocumentPicker, GRDB `AudenDb`, Canciones/Géneros/Carpetas, indexador incremental, playlists locales con mosaicos, identificación YTM |
| Fase 5 · Letras | ✅ Hecho | 13 proveedores (`lrc.red`, BiniLyrics, BetterLyrics, Portato, LyricsPlus, SimpMusic, Unison, YT Captions, YTM, Megalobiz, KuGou, LRCLIB, Genius), animación Apple Music por palabra/sílaba, offset y proveedor por canción, lote, `.lrc`/`.ttml` y tags embebidos |
| Fase 6 · Descargas | ✅ Hecho | Cola persistente GRDB con backoff/reintentos, pausa/reanudar, concurrencia 1–6, plantillas de carpeta en Archivos, tags MP4 completos + `AVAssetExportSession`, `cover.jpg` y `.lrc`/`.ttml` |
| Fase 7 · Auden DJ | ✅ Hecho | Sets temáticos en Home/Hub, parser NLP ES/EN, planner con ritmo/afinidad/exclusiones, locución Cara/Wendy con Fish Audio (`FISH_API_KEY`) o solo texto |
| Fase 8 · Spotify | ✅ Hecho | Importación solo lectura (embed + cuenta WKWebView Pathfinder v2), coincidencias recordadas GRDB + corrección manual, álbumes, artistas, playlists aditivas |
| Fase 9 · Extras | ✅ Hecho | Import/export M3U8/XSPF/JSON de Auden, backup/restauración GRDB + ajustes, scrobbling Last.fm/Libre.fm/ListenBrainz con cola de reintento, Listen Together WS (`backend/`), ajustes completos |
| Fase 10 · Pulido y entrega | ✅ Hecho | Accesibilidad VoiceOver, iconos `AppIcon.png` + `LaunchBackground` con `Logo.png`, estados vacíos/reintentos y tests finales (`PolishTests`) |
| Fase 11 · Fidelidad visual + Liquid Glass | ✅ Hecho | `AudenGlass` (iOS 26+ nativo + fallback material/sólido), `TabView` nativo + `tabViewBottomAccessory`, tipografía + Dynamic Type Android, paridad pantalla por pantalla (`docs/IOS_UI_PARITY.md`) |
| Fase 12 · Streaming YT, AutoMix IA, Letras y Paridad Apple Music | ✅ Hecho | `ZemerCipherService` + `BotGuardPoTokenService` + `ChunkedStreamResourceLoader`, AutoMix ONNX (`AutomixEngine` + `AutomixAnalyzer`), letras 120Hz con halo enmascarado `glowSweepLocations` + modo inmersivo (`IMG_1386`) + `AudioLyricsAligner` + `LyricsShareSheetView`, fondo vivo `FullCoverBlurredBackdrop`, carrusel editorial Inicio (`IMG_1382`) y animaciones Apple Music |
| Fase 13 · Paridad masiva Apple Music iOS 26 y iPhone 15 Pro | ✅ Hecho | Adaptación `AudenDeviceLayout` (`393×852` Dynamic Island + Home Indicator), barra de volumen elástica en cápsula (`SystemVolumeController`), títulos grandes nativos + carruseles de borde a borde (`contentMargins`), eliminación de `editMode` permanente en menús (`SourcesSettingsView`, `LyricsSourcesSettingsSheet`, `LyricsSettingsFormView`), reparación de botones en fila (`borderless`), esqueletos shimmer `AudenShimmerBox`, menús contextuales y doble toque para Favorito |
| Fase 14 · Audio local, YTDASH-HLS 1×, safe-area y animaciones masivas | ✅ Hecho | Mezclador `deckMixer` (`AVAudioMixerNode`) para deck doble sin crash (`IMG_1406`), soporte `ipod-library://` y carpetas con bookmark de seguridad; `NowPlayingSheetView` a pantalla completa sin franjas negras (`IMG_1405`); proxy loopback `LocalDashHlsProxy` + `Mp4FragmentTools` (`Mp4InitSanitizer` + `Mp4FragmentRemuxer`) para streaming/descarga YouTube 1× sin silencio y detección de duración fantasma; suite masiva de animaciones Apple Music (`AudenGlass` springs, `AudenSlidingPillSelector`, `AudenAnimatedEqualizerBars`, `AudenIconBounceButtonStyle`, apariciones escalonadas y transiciones numéricas en toda la app) |
| Fase 15 · Anti-salto en letras, fondo Apple Music 1:1 + selector, animaciones masivas y sincronizador IA | ✅ Hecho | Invalidación por token/generación de `scheduleSegment` + `scheduleGaplessSegment` y `seek` con tolerancia cero/clamping pre-EOF para evitar saltos de pista al tocar letras o barra; fondo Apple Music 1:1 multi-nube con `MeshGradient` 4×4 (iOS 18+) / nubes orbitales (iOS 16–17) y selector *Apple Music (Nuevo)* vs *Normal (Clásico)* con vista previa viva en Apariencia; profundidad de scroll `scrollTransition`, bordes especulares, estiramiento elástico en scrubber/volumen y resortes Apple Music; motor `AudioLyricsAligner` actualizado con aislamiento vocal estéreo Mid/Side, rechazo de percusión por spectral flatness, flujo logarítmico, captura acotada para streaming y programación dinámica 2D/Viterbi por estrofas, palabras y sílabas |
| Fase 16 · Genius/IA de canción completa, fondo reactivo al audio y pulido masivo Apple Music | ✅ Hecho | Limpieza de HTML anidado y cabeceras en `GeniusProvider`; verificación de cobertura (`>= 72%` / `Content-Range` + refresco HTTP `403/410`) y normalización dual global/local en `AudioLyricsAligner` con modulación silábica 2–8 Hz, DP 2D con salto de intros/solos y micro-refinamiento de pausas/sílabas; nuevo `AudioReactivityMonitor` (tap PCM tiempo real + fallback `VocalEnvelope` para streaming) que vuelve el fondo Apple Music y los halos reactivos al ritmo con interruptor opcional *Fondo reactivo al audio* en Apariencia; mejoras de animación y transiciones Apple Music en reproductor, mini-reproductor, puntos instrumentales, descargas, DJ y carga de Inicio |
| Fase 17 · Portada completa en bloqueo, continuidad 1:1 y desenfoque doble Apple Music | ✅ Hecho | `LockScreenArtworkService` para portada animada `3:4`/`1:1` (`MPMediaItemAnimatedArtwork` en iOS 26+, vídeo MP4 H.264 continuo sin salto o HLS animado + recorte 1200 px sin franjas para iOS 16–25) con interruptor *Portada completa en pantalla de bloqueo*; apertura y cierre continuo por resorte con escala/esquinas dinámicas entre mini reproductor y reproductor (`MainShellView`/`NowPlayingSheetView`); flujo continuo de portada, metadatos y botones entre portada completa, portada cuadrada y letras/cola (`PlayerCoverSlotKey`); dos modos de desenfoque 1:1 Apple Music (fusión óptica progresiva + mate aterciopelado en portada completa vs pliegues esculpidos en letras/detalles) y paridad de iconos limpios sin cápsulas grises |
| Fase 18 · Optimización profunda, memoria segura, sesión persistente y DisplayLink compartido | ✅ Hecho | Cachés acotados `NSCache` en `ArtworkController` + limpieza automática ante `didReceiveMemoryWarningNotification` en `AudenImageCache` y `ArtworkController`; `CachedRemoteArtworkImage` instantáneo sin parpadeo al hacer scroll; corrección de precarga de siguiente pista (`shouldReusePrefetchedStream`) + precalentamiento unificado de audio, portadas (`card`/`player`), semilla de color y letras (`ActiveLyricsController.prefetch`); persistencia/restauración de cola y posición (`PlaybackSessionSnapshot` al pausar y al pasar a segundo plano con `scenePhase` + portada restaurada al abrir); ticker adaptativo 1Hz en pausa / 4Hz activo para batería; `LyricDisplayLinkHub` único a 120Hz compartido entre todas las filas karaoke y `LyricFocusDriver`; recorte de esquinas en `softBlurImage` y capa base cero-flash en `continuousCoverView` |

## Checklist detallado

### Paso 0
- [x] Revisar `shared/`, `sharedUi/` y `web/`
- [x] Documentar arquitectura y módulos en `docs/IOS_PORT_PLAN.md`

### Fase 1 — Base
- [x] `ios/project.yml` (XcodeGen, iOS 16+, sin entitlements restringidos)
- [x] `Info.plist` con `UIBackgroundModes: audio`, privacidad de medios y `UIFileSharingEnabled`
- [x] CI `.github/workflows/ios-ci.yml` (build + tests en macOS en cada push)
- [x] Workflow manual `.github/workflows/build-ipa.yml` (solo para Fase 10)
- [x] Navegación base (Inicio, Explorar, Biblioteca, Buscar, botón DJ, rutas apiladas, mini-reproductor)
- [x] Tema estilo Apple Music (claro/oscuro/sistema, 10 colores de acento, `ArtworkPalette` desde portada, `BlurredBackdrop` de portada completa)
- [x] Tests unitarios (`ArtworkPaletteTests`, `AppAccentTests`, `AppRouterTests`)

### Fase 2 — Streaming YouTube Music
- [x] `MusicModels.swift` (`Song`, `HomeShelf`, `SearchResult`, `ArtistPageData`, `LibraryPageData`, `AccountChannel`)
- [x] `InnertubeClient.swift` (SAPISIDHASH, `visitorData` POST `/youtubei/v1/visitor_id`, `visionOS`/`ANDROID_VR`/`TVHTML5_SIMPLY`/`TVHTML5_DOWNGRADED`/`WEB_CREATOR`/`WEB_REMIX`)
- [x] `ZemerCipherService.swift` + `BotGuardPoTokenService.swift` (`player_configs.json` + `base.js` en `JavaScriptCore` sin JIT, `WKWebView` offscreen BotGuard `PoToken`)
- [x] `InnertubeParser.swift` (Home, Moods & Genres, Search + filtros, Álbumes, Playlists, Artistas, Cuenta)
- [x] `StreamResolver.swift` + `ChunkedStreamResourceLoader.swift` (caché de rechazos 10 min, sonda acotada 32KB/cola 8KB, streaming por fragmentos `512KB/1MB`, HLS audio)
- [x] `YtMusicRepository.swift` + `HomeComposer.swift` (Home híbrido + paginación + fusión de playlist en álbumes)
- [x] `YtMusicAuthStore.swift` (sesión en sandbox + login `WKWebView` + selector de canal de marca)
- [x] UI de Inicio, Explorar, Biblioteca, Buscar, Álbum/Playlist y Artista con backdrop blur por portada
- [x] Tests unitarios (`InnertubeParserTests`, `HomeComposerTests`, `StreamResolverTests`)

### Fase 3 — Reproductor y AutoMix
- [x] `AudioPlayerEngine.swift` (doble `AVAudioEngine` + doble deck, gapless, crossfade potencia constante, AutoMix con igualación de tempo en saliente y mezcla por pulso/vocales, velocidad `0.5x–2.0x`, saltar silencios por RMS, reordenación de cola `moveQueueItem`)
- [x] `AutomixEngine.swift` + `AutomixAnalyzer.swift` + `AutomixEngineAlertView.swift` (descarga reanudable SHA-256 de modelos `beat_this_final0_q8.onnx` + `vocals_umxhq_int8.onnx` de `Yahel0506/Auden`, Slaney Mel + Open-Unmix DSP en `Accelerate/vDSP` + `OnnxRuntimeBindings` con respaldo pure-vDSP)
- [x] `QueueTimeline.swift` (cola 3 niveles `USER_QUEUE`/`CONTEXT`/`AUTOPLAY`, saltos, shuffle, repetición, AutoPlay)
- [x] `EqualizerEngine.swift` + `EqualizerView` (10 slots paramétricos/shelves, 17 preajustes, modo Tono 2D, balance L/R, `PeakLimiter`, preamp)
- [x] `SleepTimerManager.swift` + `SleepTimerSheetView` (15/30/45/60 min, slider 5–720 min, tras canción actual, fade-out 30s)
- [x] `MPNowPlayingInfoCenter` + `MPRemoteCommandCenter` (controles y carátula en pantalla de bloqueo)
- [x] `AudioOutputMonitor.swift` + `AVRoutePickerView` (indicador de salida y selector AirPlay/Bluetooth/Cable/USB)
- [x] Tests unitarios (`EqualizerEngineTests`, `QueueTimelineTests`, `SleepTimerTests`, `AutomixTests`)

### Fase 4 — Biblioteca local
- [x] `AudenDb.swift` (GRDB SQLite con tablas `track`, `playlist`, `playlist_origin`, `playlist_entry`, `followed_artist`, `lyrics_variant`, `song_lyrics_pref`, `play_event`, `spotify_match`, `unlinked_pair`)
- [x] `LibraryIndexer.swift` (`MPMediaLibrary`, `UIDocumentPickerViewController` con security-scoped bookmarks, metadatos `AVURLAsset`, reconciliación incremental)
- [x] `LocalLibraryViews.swift` (pestañas Canciones, Géneros, Carpetas y Playlists locales con ordenación y menú contextual)
- [x] `LocalPlaylistsStore.swift` (crear, editar, fijar, reordenar pistas y portadas mosaico 2×2 sin cuenta)
- [x] `TrackIdentifier.swift` + `TrackMatcher.swift` (`YoutubeIdInName`, identificación automática YTM, cola de revisión y vinculación/desvinculación manual)
- [x] Tests unitarios (`AudenDbTests`, `TrackIdentifierTests`)

### Fase 5 — Letras
- [x] `LyricsModels.swift` + `LyricsParsers.swift` + `LyricsTimingSynthesizer` (silabeador ES/EN con prosodia, LRC, Enhanced A2, TTML sílabas/coros/duetos, QRC/YRC)
- [x] `AudioLyricsAligner.swift` (extractor de envolvente vocal `300–3500 Hz` y flujo espectral en `vDSP`, alineación automática de letras sin sincronizar a islas vocales y ajuste palabra por palabra a onsets)
- [x] `LyricsProviders.swift` (`lrc.red`, `BiniLyrics` ISRC, `BetterLyrics` + `Portato`, `LyricsPlus` race 6 espejos, `SimpMusic`, `Unison`, `YouTube Captions`, `YouTube Music`, `Megalobiz`, `KuGou`, `LRCLIB`, `Genius`)
- [x] `EmbeddedLyricsReader.swift` (sidecars `.lrc`/`.ttml` + tags MP4 `©lyr`/`BITCHORD_LYRICS`, MP3 `USLT`, FLAC VorbisComment, Matroska/WebM)
- [x] `LyricsRepository.swift` + `LyricsStore.swift` (caché GRDB por proveedor, preferencia y offset por canción, re-sincronización por audio, búsqueda en lote `LyricsBatchManager`, importación `.lrc`/`.ttml`)
- [x] `LyricCanvasEngine.swift` + `LyricsViews.swift` + `LyricsShareSheetView.swift` (tipografía 32pt, glow por nota sostenida `GrowingWord`, blur gradual suave, selección múltiple por pulsación larga para compartir tarjeta de letra)
- [x] Tests unitarios (`LyricsTests`)

### Fase 6 — Descargas
- [x] `DownloadLayout.swift` (plantillas de carpeta y archivo, sanitización, detección/resolución de colisiones)
- [x] `Mp4MediaTagger.swift` (atoms iTunes `©nam`/`©ART`/`©alb`/`aART`/`trkn`/`disk`/`©day`/`©cmt`/`©lyr`/`covr`/`BITCHORD_LYRICS`, parcheo `stco`/`co64`, remux `AVAssetExportSession`)
- [x] `AudenDb.swift` (`v2_downloads` con tablas `download_queue` y `downloaded_track`)
- [x] `DownloadManager.swift` (cola persistente con reintentos y backoff exponencial, sonda acotada 32KB sin `HEAD` en `googlevideo.com`, reinicio limpio al cambiar `contentLength`, remux nativo HLS `.m4a`, `cover.jpg` y sidecars en `Documents/Auden/Downloads/`)
- [x] `DownloadViews.swift` + hooks en `AudioPlayerEngine`, `LyricsStore`, `CatalogViews` y `RootPagesView`
- [x] Tests unitarios (`DownloadTests`)

### Fase 7 — Auden DJ
- [x] `DjModels.swift` + `DjRequestParser.swift` (16 estados de ánimo, décadas/géneros/exclusiones/alias ES y EN)
- [x] `DjPlanner.swift` + `DjShelves.swift` (puntuación temporal/afinidad, descanso de artistas, flow por BPM/álbum, sets temáticos)
- [x] `DjWriter.swift` + `dj_pronunciations.tsv` (plantillas ES/EN, diccionario y deletreo para TTS sin alterar texto en pantalla)
- [x] `FishVoiceService.swift` + `DjSessionManager.swift` (TTS PCM→WAV 24kHz con `FISH_API_KEY` vía Ajustes o secreto `build-ipa.yml`, fallback automático a texto)
- [x] `DjViews.swift` + integración en Home y `.dj` (barra libre, guion en vivo, Más/Menos de esto, guardar como playlist local)
- [x] Tests unitarios (`DjTests`)

### Fase 8 — Spotify
- [x] `SpotifyClient.swift` (enlace público `__NEXT_DATA__`, token harvesters WKWebView, Pathfinder v2 GQL para playlists/Likes/álbumes/artistas en solo lectura)
- [x] `SpotifyMatchesStore.swift` (tabla GRDB `spotify_match` + `TrackMatcher` con corrección manual y refresco aditivo vía `playlist_origin`)
- [x] `SpotifyViews.swift` + rutas `.transfer` y `LibraryRootView` / `LocalPlaylistDetailView`
- [x] Tests unitarios (`SpotifyTests`)

### Fase 9 — Extras
- [x] `PlaylistTransferIO.swift` (import/export M3U8, XSPF XML, JSON de Auden v1 con export directo a Archivos y menú en `LocalPlaylistDetailView`)
- [x] `LibraryBackupManager.swift` (backup/restauración JSON atómica de toda la base GRDB y preferencias, excluyendo credenciales)
- [x] `ScrobblingService.swift` (Last.fm/Libre.fm firma MD5 `api_sig`, ListenBrainz `/1/submit-listens`, observación de `AudioPlayerEngine` y cola persistente de reintento)
- [x] `ListenTogetherClient.swift` (cliente `URLSessionWebSocketTask` compatible con `backend/`, sincronización de reloj RTT, salas, controles host-only y reconexión con backoff)
- [x] `ExtrasViews.swift` + ajustes completos (`.playback`, `.accounts`, `.listenTogether`, `.accountScrobbling`, `.history`, `.replay`; Discord RPC omitido por plataforma)
- [x] Tests unitarios (`ExtrasTests`)

### Fase 10 — Pulido
- [x] Estados de error con botón de reintento, estados vacíos informativos y banners de progreso/cola en todas las vistas
- [x] Etiquetas de accesibilidad VoiceOver en controles interactivos (`PlayerViews`, `LyricsViews`, `MainShellView`, `RootPagesView`, `CatalogViews`, `LocalLibraryViews`, `DjViews`, `SpotifyViews`, `ExtrasViews`)
- [x] `AppIcon.png` (`1024x1024`) y Launch Screen (`AudenLogo` / `Logo.png` + `LaunchBackground` `#000000`) configurados en `Info.plist` y `Assets.xcassets`
- [x] Tests unitarios finales (`PolishTests`)

### Fase 19 — Correcciones críticas, Reproductor de Video con Letras Sync y Favoritos Apple Music
- [x] Eliminación de franjas negras fuera del reproductor: retirado `.clipShape` y `.scaleEffect` de `shell` en `MainShellView.swift` y eliminadas transformaciones duplicadas en `NowPlayingSheetView`
- [x] Letras sin reacomodo al avanzar: `SweptLyricCanvasView` montado en todas las filas palabra por palabra (`isNearFocus`) con `measuredSize` invariante y filas de pausa instrumental de altura fija (`36pt`)
- [x] Aislamiento de colores y portadas: `ArtworkController` dedicado por vista de detalle (`BrowseDetailView` y `ArtistDetailView`), relleno de portada/álbum en pistas y `"Top canciones"` con miniatura de canción
- [x] Reproductor dedicado de videos musicales (`VideoPlayerView.swift`): streaming HLS / MP4 muxed en `StreamResolver.resolveVideo`, modo retrato teatro + letras sincronizadas, modo cine pantalla completa con subtítulos karaoke flotantes, cambio Video↔Audio y sincronización IA en segundo plano sobre pista M4A
- [x] Botón de estrella estilo Apple Music (`AppleMusicStarButton`) con halo dorado/partículas y soporte de artistas favoritos (`FavoriteArtistsStore` + carrusel en `FavoritesListView`, funcional sin cuenta)
- [x] Transición unificada ultra fluida de abrir/cerrar reproductor con único driver de resorte y arrastre en `MainShellView.swift`
- [x] Tests unitarios (`QueueTimelineTests`: persistencia `FavoriteArtistsStore`, ranking de video muxed y tamaño invariante de `SweptLyricUIView`)

### Fase 20 — Auden Sing (DSP + IA Open-Unmix), Apertura/Cierre Hero Fluido, Fondo Portada Desenfocada y Animación AutoMix
- [x] Auden Sing — Separador vocal/instrumental (`VocalSingEngine.swift` + `VocalSingControlView.swift`):
  - DSP Mid-Side Butterworth en tiempo real (latencia cero, `VocalIsolationAudioUnit` `AUAudioUnit` in-process, corte 175 Hz / 4.4 kHz, bypass exacto al bit y `tanh` guard)
  - Separación IA completa bajo demanda con `vocals_umxhq_int8.onnx` (Open-Unmix UMX-HQ, **licencia MIT**, compartido con el store de Automix sin descarga duplicada) vía `Accelerate/vDSP` STFT/iSTFT complejo + máscara suave tipo Wiener complementaria + caché LRU `Caches/AudenStems` (300 MB / 8 canciones) y reproducción dual sincronizada al sample (`activeDeck` + `stemVocalDeck`)
  - Controles `AppleMusicSingButton`, panel táctil `AppleMusicSingPanelView` (fader vocal con háptica en 0/20/100%, 4 presets y tarjeta inline de descarga 9 MB) y `AudenSingSettingsRows` en Ajustes, Reproductor y Letras
- [x] Apertura/cierre hero ultra fluido (`MainShellView.swift` + `PlayerViews.swift`): captura real de marcos `MiniPlayerFrameKey`/`MiniArtworkFrameKey`, arrastre vertical interactivo hacia arriba desde el mini reproductor (sin bloquear hit-testing), resortes calibrados por velocidad, máscara pill→fullscreen sin franjas negras, stagger de controles (`chromeAlpha`) y Hero Artwork Continuity Bridge
- [x] Modo opcional "Portada desenfocada" (`AppTheme.swift`, `BlurredBackdrop.swift`, `RootPagesView.swift`, `PlayerViews.swift`, `VideoPlayerView.swift`): nuevo `PlayerBackdropStyle.blurredArtwork` sin capa mate opaca + toggle independiente `blurredArtworkInLyrics` ("Portada desenfocada en Letras")
- [x] Animación AutoMix (`AutomixTransitionView.swift`, `AudioPlayerEngine.swift`, `PlayerViews.swift`, `MainShellView.swift`): aura líquida prismática, morph 3D de doble portada, destello/anillo radial en el beat-match (`t = 0.5`), banner flotante Liquid Glass con BPM/progreso y badge + barra iridiscente en el mini reproductor
- [x] Tests unitarios (`VocalSingTests.swift`, `ArtworkPaletteTests.swift`, `AutomixTests.swift`): atenuación vocal DSP + preservación de graves/side, bypass bit-exact, máscara Wiener + SNR STFT/iSTFT > 45 dB, validación de store compartido, persistencia `blurredArtworkInLyrics` y handoff `AutomixVisualState`

### Fase 21 — Descargas Paralelas de Modelos, Auden Sing Vertical en Letras, Desenfoque Óptico `photo-2.jpg`, AutoMix Apple y Sheet 120fps sin Trabas
- [x] Descargas rápidas paralelas (`AutomixEngine.swift` + `VocalSingEngine.swift`): nuevo `FastResumableDownloader` con `URLSessionDataDelegate` en cola en segundo plano (sin `URLSession.shared.bytes` ni bucles `@MainActor`), 4 segmentos HTTP `Range` en paralelo (fallback automático a stream único en HTTP `200`), descarga concurrente de ambos modelos con `withThrowingTaskGroup`, ensamblaje en buffers de 256 KB y verificación SHA-256 fuera del hilo principal
- [x] Auden Sing exclusivo en Letras con barra vertical estilo Apple Music (`VocalSingControlView.swift`, `LyricsViews.swift`, `PlayerViews.swift`): eliminados botón/panel de Sing del reproductor principal (`secondaryActionBar` vuelve a 3 iconos) y el toggle de reproducción en Ajustes; nuevo `AppleMusicSingButton` (mic + sparkle) y `AppleMusicSingVerticalBar` (cápsula vertical elástica `48→54pt × 184pt` con relleno líquido blanco, inversión de color del micrófono, háptica en 0/15/100%, auto-colapso en `4.5s`, preset `sing = 0.15` y pill compacto de descarga IA 9 MB)
- [x] Desenfoque óptico progresivo `photo-2.jpg` (`AudenImageCache.swift`, `BlurredBackdrop.swift`, `PlayerViews.swift`): `makeOpticalMidBlur` (256×256, radio 11) y `makeOpticalDeepBlur` (256×384 espejo vertical, radio 32) precalculados en caché sin `.blur()` en vivo de SwiftUI; alineación 1:1 en `fullBleedPlayer` y máscara de 3 zonas (borde superior/inferior con bokeh suave y centro nítido)
- [x] AutoMix glorioso estilo Apple (`AutomixTransitionView.swift`): extracción orgánica de acentos de ambas portadas, escenario `Canvas` GPU con 3 listones refractivos tipo cristal y bokeh reactivo al pulso de BPM, cross-morph 3D con bloom elástico, barrido diagonal especular cristalino en el midpoint y banner `Capsule` Liquid Glass con emblema twin-orb en figura 8
- [x] Transición abrir/cerrar fluida y arrastre sin trabas (`MainShellView.swift`, `PlayerViews.swift`, `VideoPlayerView.swift`): `.preferredColorScheme` constante en raíz (`.dark` solo dentro del reproductor), sheet 100% GPU con `frame` constante (sin relayout de AutoLayout/MPVolumeView), `DragGesture(minimumDistance: 10, coordinateSpace: .global)` unificado por ejes con `@GestureState` de limpieza automática ante cancelación y carga diferida `380 ms` de `AppleMusicCanvas`
- [x] Tests unitarios (`AutomixTests.swift`, `ArtworkPaletteTests.swift`, `VocalSingTests.swift`): partición de rangos/ensamblaje SHA-256 offline en `FastResumableDownloader`, salidas y aspecto retrato de `makeOpticalMidBlur`/`makeOpticalDeepBlur`, y mapeo `VocalSingPreset.sing = 0.15`

### Fase 22 — Optimización integral de rendimiento (arranque, streaming, 120Hz, caché y SQLite)
- [x] Eliminación del bucle de cancelación cada 250 ms en prefetch (`AudioPlayerEngine.swift`, `LyricsStore.swift`): control `prefetchingVideoId`/`prewarmedNextVideoId`/`failedPrefetchUntil` (backoff 12s), dedup de prefetch de letras (`prefetchingKey` + `recentlyPrefetchedKeys`) y filtro de escrituras redundantes de volumen en CoreAudio/AVPlayer
- [x] Arranque de audio/video más rápido (`StreamResolver.swift`, `InnertubeClient.swift`): sesiones HTTP ajustadas (`httpMaximumConnectionsPerHost` 8/10, `waitsForConnectivity = false`, timeouts más ágiles), deduplicación in-flight (`inFlightAudio`/`inFlightVideo`), promoción sticky del último cliente ganador (`attemptKey`/`prioritizedAttempts`), carrera paralela wave-1 de los 2 primeros perfiles Phase A y probe HTTP `Range` head+tail concurrente cuando `contentLength` ya es conocido
- [x] Home instantáneo y búsqueda sin peticiones duplicadas (`MusicModels.swift`, `YtMusicRepository.swift`, `CatalogViews.swift`): `HomeFeed: Codable`, snapshot en disco `Caches/AudenHomeSnapshot.json` (stale-while-revalidate), render inmediato de Home antes de los suplementos en paralelo, caché TTL + coalescing in-flight en `YtMusicRepository`, endpoint unificado `searchSuggestionsAndTypeahead` (una sola petición por tecla con debounce 180 ms) y eliminación de `AnyShape` en `RemoteArtworkView`
- [x] Imágenes y blur CoreImage compartidos en 2 etapas (`AudenImageCache.swift`, `AppTheme.swift`, `BlurredBackdrop.swift`): caché memoria 96 MB / 360 ítems, `httpMaximumConnectionsPerHost = 12`, `prewarm(urls:targetPx:maxConcurrency:)`, `SharedBackdropBlurCache` único entre todas las vistas (con limpieza ante memory warning) y pipeline de 2 etapas priorizando `ThemeSettings.prefersOpticalBlurDefault`
- [x] Motor de letras 120Hz sin asignaciones y menor GPU blur (`LyricCanvasEngine.swift`, `LyricsViews.swift`): snapshot cacheado en `LyricDisplayLinkHub`, `hasSyncedLines` cacheado + búsqueda binaria por ventanas de transición (`buildEventBoundaries`/`enclosingWindow`), blur en vivo acotado a `distance <= 3` y cálculo de `gapEndMs` fuera del `TimelineView` de 30 fps
- [x] SQLite/GRDB y compilación Release (`AudenDb.swift`, `project.yml`): PRAGMAs `temp_store = MEMORY`, `journal_mode = WAL`, `synchronous = NORMAL`, caché 16 MB y `mmap_size = 64 MB` en DB de archivo, migración `v3_perf_indices` (7 índices sobre `track`, `play_event`, `download_queue`, `downloaded_track`) y configuración Release con `-O`, `wholemodule`, `DEAD_CODE_STRIPPING` y `DEPLOYMENT_POSTPROCESSING`
- [x] Tests unitarios (`PerformanceOptimizationTests.swift`): promoción sticky en `StreamResolver`, paridad y >95% de skip rate en `LyricFocusDriver`, round-trip/corrupción de snapshot de Home, PRAGMA WAL + 7 índices en `AudenDb` y expiración/evicción en `YtMusicRepository.TtlCache`

## Limitaciones conocidas (LiveContainer / iOS)
- Sin entitlements que requieran provisioning perfilado (App Groups, Push, CarPlay, iCloud, Siri).
- Sin JIT; toda la lógica (`ZemerCipherService` vía `JavaScriptCore`), `OnnxRuntimeBindings` (`1.24.2`), DSP vocal/beats en `Accelerate/vDSP` y ecualización corren sin JIT.
- `AVAudioSession` `.playback` puede verse limitada por el host de LiveContainer en segundo plano; la app captura errores de sesión (`AudioSessionHelper`) y sigue operando en primer plano.
- Descargas sin FFmpeg nativo usan `Mp4MediaTagger` + `AVAssetExportSession`/AVFoundation (limitado a contenedores nativos Apple como M4A/MP4/WAV/MP3 según origen).
- `FISH_API_KEY` (Auden DJ voz) y credenciales Last.fm/ListenBrainz deben configurarse en Ajustes (o como secretos en `build-ipa.yml` para `FISH_API_KEY`); sin clave, Auden DJ muestra el guion en pantalla sin bloquear la reproducción.
- Musixmatch y PaxSenix no tienen cliente directo separado en `Yahel0506/Auden`; sus catálogos quedan cubiertos mediante `LyricsPlus` y `Unison`.
- Discord Rich Presence omitido en iOS (no aplica).


