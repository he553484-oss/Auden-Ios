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
- [x] `InnertubeClient.swift` (SAPISIDHASH, `visitorData`, `SessionScope`, browse, search, library, account, player)
- [x] `InnertubeParser.swift` (Home, Moods & Genres, Search + filtros, Álbumes, Playlists, Artistas, Cuenta)
- [x] `StreamResolver.swift` (resolución nativa `/youtubei/v1/player` priorizando M4A/AAC para AVFoundation)
- [x] `YtMusicRepository.swift` + `HomeComposer.swift` (Home híbrido + paginación + fusión de playlist en álbumes)
- [x] `YtMusicAuthStore.swift` (sesión en sandbox + login `WKWebView` + selector de canal de marca)
- [x] UI de Inicio, Explorar, Biblioteca, Buscar, Álbum/Playlist y Artista con backdrop blur por portada
- [x] Tests unitarios (`InnertubeParserTests`, `HomeComposerTests`, `StreamResolverTests`)

### Fase 3 — Reproductor
- [x] `AudioPlayerEngine.swift` (doble deck `AVAudioEngine`, gapless, crossfade potencia constante, velocidad `0.5x–2.0x`, saltar silencios por RMS, caché M4A + fallback `AVPlayer`)
- [x] `QueueTimeline.swift` (cola 3 niveles `USER_QUEUE`/`CONTEXT`/`AUTOPLAY`, saltos, shuffle, repetición, AutoPlay)
- [x] `EqualizerEngine.swift` + `EqualizerView` (10 slots paramétricos/shelves, 17 preajustes, modo Tono 2D, balance L/R, `PeakLimiter`, preamp)
- [x] `SleepTimerManager.swift` + `SleepTimerSheetView` (15/30/45/60 min, slider 5–720 min, tras canción actual, fade-out 30s)
- [x] `MPNowPlayingInfoCenter` + `MPRemoteCommandCenter` (controles y carátula en pantalla de bloqueo)
- [x] `AudioOutputMonitor.swift` + `AVRoutePickerView` (indicador de salida y selector AirPlay/Bluetooth/Cable/USB)
- [x] Tests unitarios (`EqualizerEngineTests`, `QueueTimelineTests`, `SleepTimerTests`)

### Fase 4 — Biblioteca local
- [x] `AudenDb.swift` (GRDB SQLite con tablas `track`, `playlist`, `playlist_origin`, `playlist_entry`, `followed_artist`, `lyrics_variant`, `song_lyrics_pref`, `play_event`, `spotify_match`, `unlinked_pair`)
- [x] `LibraryIndexer.swift` (`MPMediaLibrary`, `UIDocumentPickerViewController` con security-scoped bookmarks, metadatos `AVURLAsset`, reconciliación incremental)
- [x] `LocalLibraryViews.swift` (pestañas Canciones, Géneros, Carpetas y Playlists locales con ordenación y menú contextual)
- [x] `LocalPlaylistsStore.swift` (crear, editar, fijar, reordenar pistas y portadas mosaico 2×2 sin cuenta)
- [x] `TrackIdentifier.swift` + `TrackMatcher.swift` (`YoutubeIdInName`, identificación automática YTM, cola de revisión y vinculación/desvinculación manual)
- [x] Tests unitarios (`AudenDbTests`, `TrackIdentifierTests`)

### Fase 5 — Letras
- [x] `LyricsModels.swift` + `LyricsParsers.swift` (LRC, Enhanced A2 con entidades HTML y `<R>`, TTML sílabas/coros `x-bg`/duetos `ttm:agent`, Karaoke QRC/YRC)
- [x] `LyricsProviders.swift` (`lrc.red`, `BiniLyrics` ISRC, `BetterLyrics` + `Portato`, `LyricsPlus` race 6 espejos, `SimpMusic`, `Unison`, `YouTube Captions`, `YouTube Music`, `Megalobiz`, `KuGou`, `LRCLIB`, `Genius`)
- [x] `EmbeddedLyricsReader.swift` (sidecars `.lrc`/`.ttml` + tags MP4 `©lyr`/`BITCHORD_LYRICS`, MP3 `USLT`, FLAC VorbisComment, Matroska/WebM)
- [x] `LyricsRepository.swift` + `LyricsStore.swift` (caché GRDB por proveedor, preferencia y offset por canción, búsqueda en lote `LyricsBatchManager`, importación `.lrc`/`.ttml`)
- [x] `LyricsViews.swift` + integración en `NowPlayingSheetView` y Ajustes (animación palabra/sílaba estilo Apple Music, selector de proveedor, offset, prioridad arrastrable)
- [x] Tests unitarios (`LyricsTests`)

### Fase 6 — Descargas
- [x] `DownloadLayout.swift` (plantillas de carpeta y archivo, sanitización, detección/resolución de colisiones)
- [x] `Mp4MediaTagger.swift` (atoms iTunes `©nam`/`©ART`/`©alb`/`aART`/`trkn`/`disk`/`©day`/`©cmt`/`©lyr`/`covr`/`BITCHORD_LYRICS`, parcheo `stco`/`co64`, remux `AVAssetExportSession`)
- [x] `AudenDb.swift` (`v2_downloads` con tablas `download_queue` y `downloaded_track`)
- [x] `DownloadManager.swift` (cola persistente con reintentos y backoff exponencial `5s/15s/45s`, pausa/reanudar, concurrencia `1...6`, solo Wi-Fi con `NWPathMonitor`, `cover.jpg` y sidecars `.lrc`/`.ttml` en `Documents/Auden/Downloads/`)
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

## Limitaciones conocidas (LiveContainer / iOS)
- Sin entitlements que requieran provisioning perfilado (App Groups, Push, CarPlay, iCloud, Siri).
- Sin JIT; toda la lógica y el DSP de ecualización corren nativos en Swift/Accelerate/AVFoundation.
- `AVAudioSession` `.playback` puede verse limitada por el host de LiveContainer en segundo plano; la app captura errores de sesión (`AudioSessionHelper`) y sigue operando en primer plano.
- Descargas sin FFmpeg nativo usan `Mp4MediaTagger` + `AVAssetExportSession`/AVFoundation (limitado a contenedores nativos Apple como M4A/MP4/WAV/MP3 según origen).
- `FISH_API_KEY` (Auden DJ voz) y credenciales Last.fm/ListenBrainz deben configurarse en Ajustes (o como secretos en `build-ipa.yml` para `FISH_API_KEY`); sin clave, Auden DJ muestra el guion en pantalla sin bloquear la reproducción.
- Musixmatch y PaxSenix no tienen cliente directo separado en `Yahel0506/Auden`; sus catálogos quedan cubiertos mediante `LyricsPlus` y `Unison`.
- Discord Rich Presence omitido en iOS (no aplica).

