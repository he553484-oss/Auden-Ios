# Estado del Port iOS — Auden (`ios-port`)

Repositorio fuente: [Yahel0506/Auden](https://github.com/Yahel0506/Auden) (fork de [BitChord](https://github.com/kushagrasinghx/BitChord), **GPL-3.0**).
Animación de letras basada en [am-lyrics](https://github.com/binimum/am-lyrics).

## Resumen por fase

| Fase | Estado | Resumen |
|---|---|---|
| Paso 0 · Decisión técnica | ✅ Hecho | SwiftUI iOS 16+ + GRDB (`docs/IOS_PORT_PLAN.md`) |
| Fase 1 · Base, navegación y tema | ✅ Hecho | Proyecto XcodeGen, CI macOS en verde, tabs, tema Apple Music claro/oscuro, paleta portada, backdrop blur |
| Fase 2 · Streaming YouTube Music | 🔄 En verificación | InnerTube API, StreamResolver, búsqueda + sugerencias, Home híbrido, álbumes, artistas, playlists, cuenta WKWebView |
| Fase 3 · Reproductor | ⏳ Pendiente | AVFoundation/AVAudioEngine, cola, gapless, crossfade, velocidad, sleep timer, EQ, skip silence, Now Playing + pantalla de bloqueo |
| Fase 4 · Biblioteca local | ⏳ Pendiente | MPMediaLibrary + UIDocumentPicker, GRDB `AudenDb`, Canciones/Géneros/Carpetas, indexador, playlists locales, vínculo con streaming |
| Fase 5 · Letras | ⏳ Pendiente | LRCLIB, Musixmatch, Genius, KuGou, Megalobiz, BetterLyrics, PaxSenix, animación por palabra, proveedor/offset por canción, lote, `.lrc`/`.ttml`/tags |
| Fase 6 · Descargas | ⏳ Pendiente | Cola persistente con backoff, pausa, concurrencia, plantillas de carpeta, tags, `cover.jpg` + letras en Archivos, `AVAssetExportSession` |
| Fase 7 · Auden DJ | ⏳ Pendiente | Sets temáticos en Home, motivo hablado, Fish Audio ES/EN (`FISH_API_KEY`) con fallback texto |
| Fase 8 · Spotify | ⏳ Pendiente | Importación solo lectura, coincidencias recordadas con corrección manual, álbumes, artistas, playlists auto-actualizables |
| Fase 9 · Extras | ⏳ Pendiente | M3U8/XSPF/JSON, backup/restauración, Last.fm, ListenBrainz, Listen Together WS (`backend/`), ajustes completos |
| Fase 10 · Pulido y entrega | ⏳ Pendiente | Rendimiento, errores, estados vacíos, accesibilidad, iconos/launch `Logo.png`, `build-ipa.yml` final |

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

## Limitaciones conocidas (LiveContainer / iOS)
- Sin entitlements que requieran provisioning perfilado (App Groups, Push, CarPlay, iCloud, Siri).
- Sin JIT; toda la lógica y DSP corren nativos en Swift/Accelerate/AVFoundation.
- `AVAudioSession` `.playback` puede ser limitado por el host de LiveContainer en segundo plano; la app captura errores de sesión y sigue funcionando en primer plano.
- Discord Rich Presence omitido en iOS (no aplica).
- Descargas sin FFmpeg nativo en Fase 6 usarán `AVAssetExportSession`/AVFoundation (limitado a contenedores nativos Apple como M4A/MP4/WAV/MP3 según fuente).
