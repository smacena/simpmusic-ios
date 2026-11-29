# Mapa do SimpMusic original (referência para o port iPhone)

Gerado a partir de `maxrave-dev/SimpMusic` no commit `1f6cae32` e do submódulo `core` no commit `36db877b`, em 2026-11-29.

Uso: antes de portar uma funcionalidade, localize o caminho aqui e leia só o trecho necessário, com `grep` ou com leitura por linhas. Não leia arquivos inteiros. Os caminhos são relativos à raiz do repositório original. Os arquivos em `core/` vêm do submódulo.

## Telas (Compose)

Base: `composeApp/src/commonMain/kotlin/com/maxrave/simpmusic/ui/screen/`

- `home/HomeScreen.kt`: início, com prateleiras e chips de humor.
- `home/SettingScreen.kt`: configurações. Lógica em `viewModel/SettingsViewModel.kt`.
- `home/EqualizerSection.kt`, `AudioEffectsSection.kt`, `AutoEqPicker.kt`, `EqualizerPresets.kt`: equalizador, efeitos e perfis AutoEq.
- `home/ListenTogetherScreen.kt` e `ListenTogetherSettingsScreen.kt`: ouvir junto.
- `home/MoodScreen.kt`, `home/NotificationScreen.kt`.
- `home/analytics/`: estatísticas. O recibo está em `ListeningReceipt.kt`.
- `home/wrapped/`: retrospectiva anual em cartões.
- `library/`: biblioteca (`LibraryScreen.kt`), playlists locais (`LocalPlaylistScreen.kt`), playlists dinâmicas (`LibraryDynamicPlaylistScreen.kt`), `MixForYouScreen.kt`.
- `other/`: busca (`SearchScreen.kt`), artista (`ArtistScreen.kt`), álbum (`AlbumScreen.kt`), playlist (`PlaylistScreen.kt`), podcasts, navegação por categorias (`BrowseScreen.kt`), registro de atividade (`AppLogScreen.kt`), créditos, rádio (`RadioBuilderScreen.kt`) e `UnofficialBuildScreen.kt`.
- `login/`: `LogInScreen.kt`, `SpotifyLoginScreen.kt`, `LastfmLoginScreen.kt`, `DiscordOAuthLoginScreen.kt`.
- Navegação: `ui/navigation/graph/` (`AppNavigationGraph.kt`, `HomeScreenGraph.kt`, `LibraryScreenGraph.kt`, `ListScreenGraph.kt`, `LoginScreenGraph.kt`). Raiz do app em `App.kt`.

## Tela de reprodução (Now Playing)

- Casca comum, que não muda entre estilos: `ui/screen/player/NowPlayingScreen.kt`.
- Estilos, um arquivo por estilo em `ui/screen/player/content/`:
  - `NowPlayingContentSpotify.kt` (padrão)
  - `NowPlayingContentM3Expressive.kt` (com `expressive/`)
  - `NowPlayingContentAppleMusic.kt` (com `applemusic/`)
  - `NowPlayingContentSoundCloud.kt` (com `soundcloud/`)
  - `NowPlayingContentState.kt`: contrato de estado e ações que todos os estilos recebem.
- Tela cheia: `ui/screen/player/FullscreenPlayer.kt`.
- Letras: `ui/component/LyricsView.kt`. Letras em tela cheia: `ui/component/FullscreenLyricsContent.kt`.
- Ações: `CommentsBottomSheet` lê `viewModel/CommentsViewModel.kt`.

## Reprodução (motor)

- Handler Android: `core/data/src/androidMain/kotlin/com/maxrave/data/mediaservice/MediaServiceHandlerImpl.kt`.
- Handler Desktop: `core/data/src/jvmMain/kotlin/com/maxrave/data/mediaservice/JvmMediaPlayerHandlerImpl.kt`.
- Adaptador Android com crossfade (ExoPlayer): `core/media/media3/src/main/java/com/maxrave/media3/exoplayer/CrossfadeExoPlayerAdapter.kt`.
- Adaptador Desktop (libmpv): `core/media/media-jvm/src/main/java/com/simpmusic/media_jvm/mpv/MpvPlayerAdapter.kt`.
- Crossfade automático (AutoMix), que decide onde a transição cai:
  - `core/domain/src/commonMain/kotlin/com/maxrave/domain/mediaservice/automix/TransitionPlanner.kt`
  - `core/domain/src/commonMain/kotlin/com/maxrave/domain/mediaservice/automix/TrackStructureAnalyzer.kt`
- Limite de histórico da fila de rádio: `core/domain/src/commonMain/kotlin/com/maxrave/domain/mediaservice/handler/RadioQueueTrim.kt`.
- Efeitos de áudio (Android, no pipeline do Media3), em `core/media/media3/src/main/java/com/maxrave/media3/audio/`:
  - `EqualizerAudioProcessor.kt`
  - `EchoAudioProcessor.kt` e `EchoKernel.kt` (delay)
  - `EightDAudioProcessor.kt` (8D)
  - `SleepFadeAudioProcessor.kt` (fade do timer de sono)
- Definição compartilhada de 8D e órbita: `core/domain/src/commonMain/kotlin/com/maxrave/domain/data/player/EightDEffect.kt` e `EightDOrbit.kt`.
- Forma de onda (SoundCloud, AutoMix): `core/media/media3/src/main/java/com/maxrave/media3/waveform/` (`WaveformAudioSink.kt`, `WaveformReader.kt`).
- Transmissões ao vivo: `core/domain/src/commonMain/kotlin/com/maxrave/domain/data/player/LiveStreamRegistry.kt`.
- Controle de saída de áudio (Desktop): `core/media/media-jvm/` (mpv).

## Letras

- Biblioteca de provedores: `core/service/lyricsService/src/commonMain/kotlin/org/simpmusic/lyrics/`.
  - `parser/`: inclui o parser de Lyricsfile (LRCLIB).
  - `romanization/`: `LyricsRomanizer.kt` e `RomanizationLanguage.kt`.
- Repositório de romanização: `core/data/src/commonMain/kotlin/com/maxrave/data/lyrics/LyricsRomanizerRepositoryImpl.kt`.

## Streams, extração e cache

- Cliente do YouTube Music: `core/service/kotlinYtmusicScraper/src/commonMain/kotlin/com/maxrave/kotlinytmusicscraper/` (`Ytmusic.kt`, `YouTube.kt`).
- Páginas e parsers: `.../kotlinytmusicscraper/pages/` (inclui `CommentsPage.kt`).
- Decodificação de cifras no aparelho: `.../kotlinytmusicscraper/extractor/FaradayJsDecoder.kt`, nas pastas `jvmMain` e `androidMain`.
- Repositório de streams: `core/data/src/commonMain/kotlin/com/maxrave/data/repository/StreamRepositoryImpl.kt`.
- Cache de áudio: `core/media/media3/src/main/java/com/maxrave/media3/repository/CacheRepositoryImpl.kt`.

## Downloads

- Android: `core/media/media3/src/main/java/com/maxrave/media3/service/download/` (`DownloadUtils.kt`, `MusicDownloadService.kt`).
- Desktop: `core/media/media-jvm/src/main/java/com/simpmusic/media_jvm/download/DownloadUtils.kt`.
- Downloads inteligentes: marcados por `SMART_DOWNLOAD` em `core/data/src/commonMain/kotlin/com/maxrave/data/repository/SongRepositoryImpl.kt`, com a lógica de ranking em `DownloadUtils.kt` (Android).

## Dados e preferências

- Banco e consultas: `core/data/src/commonMain/kotlin/com/maxrave/data/db/datasource/LocalDataSource.kt`. Esquemas do Room em `core/data/schemas/`.
- Preferências (DataStore): `core/data/src/commonMain/kotlin/com/maxrave/data/dataStore/DataStoreManagerImpl.kt`.
- Constantes e chaves de configuração: `core/common/src/commonMain/kotlin/com/maxrave/common/Config.kt`.
- Backup e restauração: `composeApp/src/jvmMain/kotlin/com/maxrave/simpmusic/viewModel/SettingsViewModel.jvm.kt` (Desktop, `backupNative` e `restoreNative`).

## Contas e serviços externos

- Spotify (login e Canvas): `core/service/spotify/src/commonMain/kotlin/com/maxrave/spotify/auth/SpotifyAuth.kt`.
- Last.fm: `core/data/src/commonMain/kotlin/com/maxrave/data/lastfm/LastfmScrobbler.kt`.
- Discord: `core/data/src/commonMain/kotlin/com/maxrave/data/repository/DiscordRepositoryImpl.kt` e `core/service/discord/` (`DiscordGateway.kt`).
- Importação de cookies pelo navegador (Desktop): `core/data/src/jvmMain/kotlin/com/maxrave/data/browserlogin/BrowserLoginRepositoryImpl.kt`.
- IA (chaves, provedores e tradução): `core/service/aiService/`.
- Gosto musical por IA: `core/data/src/commonMain/kotlin/com/maxrave/data/repository/TasteRepositoryImpl.kt` e `composeApp/.../ui/component/taste/ShareTasteSheet.kt`.
- SponsorBlock: configurado em `Config.kt` e em `DataStoreManagerImpl.kt`.

## Sincronizações

- Login Sync (login de telefone para computador, pelo QR):
  - Transporte: `core/service/loginSync/` (`LoginSyncClient.kt` em `commonMain`, `LoginSyncServer.kt` em `jvmMain`).
  - Telas e estado: `composeApp/.../viewModel/LoginSyncHostViewModel.kt`.
- Sincronização de biblioteca:
  - Motor: `core/data/src/commonMain/kotlin/com/maxrave/data/librarysync/SyncEngine.kt`.
  - Computador: `core/data/src/jvmMain/kotlin/com/maxrave/data/librarysync/LibrarySyncHostRepositoryImpl.kt`.
  - Estado da tela: `composeApp/.../viewModel/LibrarySyncViewModels.kt`.
- Ouvir junto: `core/data/src/commonMain/kotlin/com/maxrave/data/listentogether/ListenTogetherRepositoryImpl.kt` e `core/service/listenTogether/`.

## Estatísticas e retrospectiva

- Repositório de análises: `core/data/src/commonMain/kotlin/com/maxrave/data/repository/AnalyticsRepositoryImpl.kt`.
- Retrospectiva: `composeApp/.../viewModel/WrappedViewModel.kt` e `ui/screen/home/wrapped/`.
- Recibo: `ui/screen/home/analytics/ListeningReceipt.kt`.

## Reconhecimento de música (Android)

- `composeApp/src/androidMain/kotlin/com/maxrave/simpmusic/recognition/SongRecognizer.kt` (tela em `expect/ui/SongRecognition.android.kt`).

## Desktop

- Ponto de entrada: `desktopApp/src/jvmMain/kotlin/com/maxrave/simpmusic/Main.kt`.
- Controle de quadros: `composeApp/src/jvmMain/kotlin/com/maxrave/simpmusic/DesktopFrameGovernor.kt`.
- Arraste de janela no macOS: `composeApp/src/jvmMain/kotlin/com/maxrave/simpmusic/ui/component/MacWindowDrag.kt`.

## Tema

- `composeApp/src/commonMain/kotlin/com/maxrave/simpmusic/ui/theme/Theme.kt`.
- Vidro líquido: aparece em `App.kt` e `Theme.kt`.
- Ícones: `composeApp/src/commonMain/kotlin/com/maxrave/simpmusic/ui/icon/`.

## Lacunas deste mapa

- A pasta de comentários na interface e a lógica de promoções (`PromoSelection`) não estão listadas com caminho de código. Só há o teste de `PromoSelection` em `composeApp/src/jvmTest/`. Para achar o código principal, use `grep` pelo nome.
- Nenhum item aqui foi confirmado por execução. Os caminhos foram conferidos no clone de 2026-11-29.
