# Plan Técnico de Port iOS — Auden

Basado en `Yahel0506/Auden` (fork de [BitChord](https://github.com/kushagrasinghx/BitChord), licencia **GPL-3.0**; animación de letras basada en [am-lyrics](https://github.com/binimum/am-lyrics)).

## 1. Análisis de módulos existentes (Paso 0)

- **`shared/`**: Kotlin Multiplatform con `androidTarget` y `jvm`, **sin target iOS** (`iosArm64` / `iosSimulatorArm64`). Solo `commonMain` (modelos de datos, curvas de ecualizador, `PeakLimiter`, `TransitionPlanner`, modelos `ListenTogether`) es Kotlin puro; `jvmSharedMain` (usado por Android y Desktop) depende de librerías JVM (`ktor-client-okhttp`, `innertubex`, `NewPipeExtractor`, `jsoup`, `onnxruntime`).
- **`sharedUi/`**: Compose Multiplatform con `androidTarget` y `jvm`, **sin target iOS**. Casi toda la UI reside en `jvmSharedMain` y `androidMain` (`palette-ktx`, `activity-compose`, Skiko desktop, Haze).
- **`web/`**: Workspace TypeScript/pnpm (`@bitchord/app`, `@bitchord/extension`, `connect`, `dj`, `shared`), orientado a navegador y extensión web.
- **`app/`**: App Android completa (Jetpack Compose, Media3, Room `AudenDb`, MediaStore, descargas, DJ con IA, importación Spotify, Last.fm/ListenBrainz, Listen Together).

**Decisión técnica**: **App nativa en SwiftUI (iOS 16.0+)** con **GRDB.swift** para la base de datos local (ya que SwiftData requiere iOS 17+), usando `app/`, `shared/` y `sharedUi/` como especificación funcional. Evita reescribir los puentes JVM de `innertubex`/`NewPipeExtractor`/`ktor-okhttp`/`onnxruntime` en Kotlin/Native y permite audio y UI nativos estilo Apple Music.

## 2. Arquitectura de módulos (`ios/`)

| Módulo (`ios/Auden/`) | Origen funcional Android/Shared | Implementación iOS |
|---|---|---|
| `App/` & `Theme/` | `MainActivity.kt`, `Theme.kt`, `AppAccent.kt`, `ArtworkPalette.kt`, `BlurredBackdrop.kt` | `AudenApp`, `AppTheme`, `AppAccent`, `ArtworkPalette` (CGImage+HSL), `BlurredBackdrop` |
| `Navigation/` | `AppNavigator.kt`, `FloatingBottomBar` | `AppTab`, `AppRouter`, `MainShellView` (4 tabs + botón DJ + mini-reproductor) |
| `Core/` & `Library/` | `AudenDb` (Room), `MediaStore`, `local/` | `GRDB.swift` (`AudenDb`), `MPMediaLibrary`, `UIDocumentPickerViewController`, indexador incremental |
| `Networking/` (Streaming) | `shared/jvmSharedMain` InnerTubeX | Cliente InnerTube nativo (`URLSession` + `Codable`), cuenta/cookies, Home híbrido, búsqueda |
| `Audio/` | Media3, `EqualizerCurve`, `PeakLimiter`, `TransitionPlanner` | `AVAudioEngine` + `AVAudioPlayerNode` / `AVPlayer`, EQ paramétrico, crossfade, gapless, skip silence, `MPNowPlayingInfoCenter` / `MPRemoteCommandCenter` |
| `Lyrics/` | Proveedores letras, `SyncedLyricsPanel`, `am-lyrics` | LRCLIB, Musixmatch, Genius, KuGou, Megalobiz, BetterLyrics, PaxSenix; `.lrc`/`.ttml`/tags ID3/MP4; animación por palabra |
| `Downloads/` | Cola Room, `ffmpeg`/tags | Cola persistente con reintentos/backoff, carpetas por plantilla, `AVAssetExportSession` (M4A/AAC/ALAC) + tags MP4/ID3 + `cover.jpg` + `.lrc` en Archivos |
| `DJ/` | `dev/auden/dj`, `assets/dj` | Sets temáticos, texto en pantalla, TTS Fish Audio vía `FISH_API_KEY` |
| `Transfer/` & `Extras/` | `dev/auden/transfer`, `backend/` | Spotify solo lectura/match manual, M3U8/XSPF/Auden JSON, backup/restore, Last.fm, ListenBrainz, Listen Together WS |

## 3. Restricciones LiveContainer (sideload sin firma)

- **Sin entitlements restringidos**: sin App Groups, Push Notifications, CarPlay, iCloud, SiriKit ni JIT.
- **Audio en segundo plano**: `UIBackgroundModes = ["audio"]` en `Info.plist` y `AVAudioSession.sharedInstance().setCategory(.playback)` protegido contra fallos si el contenedor host lo restringe, manteniendo reproducción estable en primer plano.
- **Privacidad y Archivos**: `NSAppleMusicUsageDescription`, `UIFileSharingEnabled = YES`, `LSSupportsOpeningDocumentsInPlace = YES`.
- **CI**: `ios-ci.yml` en cada push (compilación + `xcodebuild test` sin firma); `build-ipa.yml` manual (`workflow_dispatch`) únicamente al cierre de la Fase 10.
