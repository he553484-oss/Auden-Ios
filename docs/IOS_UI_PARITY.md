# Paridad visual Android → iOS (Fase 11)

Fuente: `Yahel0506/Auden@main` (`app/`, `sharedUi/`). Android imita iOS: barra flotante en píldora, mini reproductor en píldora,
"liquid glass" con shader de refracción (Android 12+) o Haze como respaldo. En iOS el vidrio es nativo (iOS 26+) con material como respaldo.

## (a) Android (archivo y valor) → iOS

| Android | Valor real | iOS |
|---|---|---|
| `ui/theme/Theme.kt` `DarkColors/LightColors` | surface `0D0D0F`/`F7F7F9`, surfaceVariant `1C1C1E`/`F2F2F7`, onSurfaceVariant `8E8E93`/`6E6E73`, outline `2C2C2E`/`E5E5EA` | `AppThemeColors` (Fase 1, ya idéntico) |
| `Theme.kt` `BitChordTypography` | SF Pro; pesos dibujados un corte más ligeros (W800→Bold, W700→Semibold, W600→Medium); tracking −0.5/−0.4/−0.25/−0.2/0.05/0.2/0.3/0.25/0.3 | `AppTypography` + `AppTextStyle.tracking` + `.audenFont(_:)` |
| `Theme.kt` `LegacyTypography` | tracking −0.8/−0.7/−0.4/−0.3/−0.2 | `AppTypographyMode.legacy` |
| `FloatingBottomBar.kt` | `NAV_BAR_GUTTER 19dp`, `NAV_BAR_LIFT 6dp`, `PILL_INSET 4dp`, gap 6dp, `TAB_ICON_SIZE 28dp`, etiqueta 10sp +0.5 | `AudenMetrics`, `FloatingPillTabBar` (iOS < 26) |
| `FloatingBottomBar.kt` `GlassSpring` | spring(damping 0.72, stiffness 320) | `Animation.audenGlassSpring` (response 0.351 s) |
| `FloatingBottomBar.kt` indicador | accent a 14 %, `STRETCH 0.16`, `SQUASH 0.5` | `matchedGeometryEffect` + spring (el estiramiento queda sin igualar: ver §c) |
| `LiquidGlass.kt` `GLASS_EDGE_*` | borde 0.4dp blanco 5.5 % | `audenGlass(edgeWidth:edgeOpacity:)` en respaldo |
| `LiquidGlass.kt` `navGlass` | blur 0.2, vibrancy 1.95, depth 0.8, rim 0.45dp, tinte blanco 66 % (claro) | iOS 26: `glassEffect(.regular)`; < 26: `.ultraThinMaterial` |
| `LiquidGlass.kt` `GLASS_PRESS_GROW` | 1.14 al tocar | `.interactive()` nativo; respaldo `AudenFallbackGlassButtonStyle` (1.14) |
| `MiniPlayer.kt` | píldora, arte 40dp/8dp, padding 12h·8v, glifo 40dp, gap 8dp, borde 0.5dp blanco 10 % | `MiniPlayerContent` + `.tabViewBottomAccessory` (iOS 26) / `MiniPlayerPill` |
| `PlayerFrost.kt` `playerBarSurface` | `141414` α 0.92 + borde 0.5dp blanco 10 % | `audenGlass(solidFill:)` bajo Reducir transparencia |
| `OptimizedHaze.kt` `menuFrost` | blur 24dp, fill `1C1C1E` α 0.80 | menús/hojas nativas (material del sistema) |
| `HeroFade.kt` | `FRACTION 0.52` | `FullCoverBlurredBackdrop` (Fase 1) |
| `PlayerLyrics.kt` | línea sincronizada 34sp/41, no sincronizada 30sp/38, ExtraBold (=Bold) | `LyricsViews` 34/30 bold |
| `PlayerLyrics.kt` | `UNSUNG_ALPHA 0.45`, `INACTIVE_SCALE 0.98`, glow 6dp α 0.62, `WORD_RISE 2dp` | idem |
| `PlayerLyrics.kt` | `LYRIC_EASING cubic(0.41,0,0.12,0.99)`, 400 ms | `Animation.audenLyric` |
| `PlayerLyrics.kt` | coro 23/29sp, sub-letra 20/25sp α 0.85, sub-coro 16/21sp | 23 / 20 pt |
| `PlayerControls.kt` | acción inferior 44dp, icono 26dp, mosaico activo 35dp r7 α 0.62; salto 53dp | botones 44 pt en vidrio; saltos 34 pt |
| `NowPlayingScreen.kt` | título 20sp (`titleLarge`), izquierda, miniatura 54dp, deslizar portada/cerrar | `.titleLarge` izquierda, swipe pista + drag-to-dismiss + transición |
| `ExploreScreen.kt` | `MOOD_CARD_ASPECT 1.72`, `22dp` radio, `12dp` gap, gradiente duotono | tarjetas `1.72` radio 22 pt duotono + scrim + texto blanco |
| `DetailScreen.kt` | `SLEEVE_FRACTION 0.76` r12 s18, `RELEASE_SIDE_BUTTON 50dp` gap 14 | portada 268 r12 s18 + botones 50 pt en `AudenGlassContainer` |
| `ArtworkPalette.kt`, `ArtworkMeshBackdrop.kt` | paleta de portada, malla de color | `ArtworkPalette.swift` / `BlurredBackdrop.swift` (Fase 1) |
| `res/` iconos Material | `play_arrow`, `skip_next`, `queue_music`, `bedtime`, `lyrics`… | SF Symbols `play.fill`, `forward.fill`, `list.bullet`, `moon.zzz`, `quote.bubble` |

## (b) Checklist por pantalla

- [x] Tema, tipografía y Dynamic Type (`AppTextStyle` con tracking + pesos dibujados + `dynamicScale`, Reducir movimiento y Reducir transparencia sólidos)
- [x] Componente `AudenGlass` (`Theme/AudenGlass.swift`): `glassEffect`, `GlassEffectContainer`, `glassEffectID`, `.glass`/`.glassProminent`, respaldo material, sólido con Reducir transparencia
- [x] Barra de pestañas: `TabView` nativo + `tabBarMinimizeBehavior(.onScrollDown)` + rol búsqueda (iOS 26); píldora flotante (iOS < 26)
- [x] Mini reproductor: `tabViewBottomAccessory` (iOS 26) proporcionado 1:1 (`IMG_1382`, `IMG_1376`) con transición asimétrica según dirección de salto / píldora de vidrio (`iOS < 26`)
- [x] Reproductor completo (`IMG_1374`): áreas seguras reales para Dynamic Island (`59pt`) y Home Indicator (`34pt`) en iPhone 15 Pro via `AudenDeviceLayout`, portada `14pt` adaptativa (escala `0.79x` en pausa, doble toque para Favorito con `StarBurstOverlay`), dock inferior de 3 botones con feedback elástico, barra de volumen en cápsula elástica con overscroll háptico (`SystemVolumeController`), scrubber elástico (`7→11.5pt`), menú `•••` agrupado en 3 secciones y hojas `.audenSheetStyle()`
- [x] Letras (`IMG_1373`, `IMG_1378`, `IMG_1386`): tipografía 32pt bold, blur gradual (`0–5.4pt`), halo `glowLayer` enmascarado al progreso de barrido (sin iluminar toda la palabra), modo inmersivo pantalla completa al ocultar controles tras 4.5s de reproducción, puntos instrumentales animados, pulsación larga estable, hoja compartible con `safeAreaInset` + `numericText()` y selectores/offset estilizados sin `editMode` permanente
- [x] Cola de reproducción (`IMG_1375`): 4 cápsulas iguales con `AudenCardPressStyle`, `contentMargins(.top, 0)` pegado a la cabecera `"Seguir reproduciendo"`, filas arrastrables con insignia `[E]` y deslizar/menú para quitar
- [x] Home (`IMG_1382`) y Explorar: `.navigationTitle` grande nativo con avatar en barra superior (sin botón suelto a la izquierda), carruseles edge-to-edge con `contentMargins` y tarjetas adaptativas `AudenDeviceLayout` + borde especular + menús contextuales, banner DJ en vidrio, esqueletos shimmer `AudenShimmerBox` y categorías en Buscar con íconos y animación de chips
- [x] Biblioteca, Álbum/Playlist (`IMG_1376`), Artista (`IMG_1377`), Descargas, DJ, Spotify y Ajustes: título colapsable por scroll en detalles (`HeroNavCollapsePreferenceKey`), toolbar de 2 botones sin amontonamiento, acceso directo a DJ en Biblioteca, `AccountSheetView` y `SettingsRootView` con insignias de color redondeadas, corrección de `editMode` y botones `borderless` en formularios/listas, unificación de tema en `ExtrasViews`
- [ ] No igualable sin shader propio: estiramiento líquido de píldora (`STRETCH`/`SQUASH`) y refracción `MixGlass` (ver §c)

## (c) No igualable
- Refracción AGSL/`RuntimeShader` de `MixGlass` y `navGlass`: iOS 26 usa el vidrio del sistema (otra física).
- `additiveChrome`/`vibrantChrome` (`BlendMode.ColorDodge`): sin equivalente directo en SwiftUI.
- Estiramiento del indicador: en iOS 26 lo hace el sistema; < 26 se anima con `matchedGeometryEffect`.

