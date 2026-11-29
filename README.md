# Xmusic

給 Windows、macOS、Android 的私人音樂播放器。搜尋 Jamendo、Wikimedia Commons 與 Live Music Archive 可直接播放的錄音。連上 Xmusic 私人服務後，三台裝置可同步歌單與配對結果。

## 啟動私人服務

1. 線上搜尋與播放可直接使用。要儲存、匯入與同步歌單，請準備 Node.js 24.22 或以上版本。要串流自己的音檔，再安裝 Navidrome。
2. 複製 `.env.example` 為 `.env`。填入專用的隨機連線金鑰 XMUSIC_TOKEN。使用 Navidrome 時再填它的使用者名稱及密碼。可以用 `node -e "console.log(require('node:crypto').randomBytes(32).toString('hex'))"` 產生金鑰。
3. 在專案根目錄執行 `npm start`。服務監聽 `127.0.0.1:8731`，歌單與喜好保存在 `data/xmusic.sqlite`。跨裝置請透過自己的 HTTPS 反向代理連至此服務，三端使用同一個網址與金鑰。金鑰的持有者可管理整個私人曲庫。
4. 在 App 的「管理」輸入服務網址與金鑰，點「儲存並連線」。有私人音檔時，輸入從伺服器可到達的 Navidrome 網址，點「儲存並掃描曲庫」。手機可開啟本機省流模式。新增音檔後再次掃描。

## 從帳號匯入歌單

先在管理頁連上 Xmusic 私人服務，再點「設定來源帳號登入」。每個來源只需設定一次。將畫面顯示的回呼網址完整登記到來源平台。Windows 本機服務使用 127.0.0.1；跨裝置使用瀏覽器能開啟的同一個 HTTPS 服務網址。

- Spotify：在 [Spotify Developer Dashboard](https://developer.spotify.com/dashboard) 建立 Web API 應用程式，登記回呼網址，將 Client ID 填入管理頁。開發模式需要開發者 Premium 帳號並登記測試使用者。可選自己的歌單、可讀取的協作歌單及「喜歡的歌曲」。[Spotify Web API v1 歌單權限](https://developer.spotify.com/documentation/web-api/reference/get-playlists-items)
- YouTube / YouTube Music：在 Google Cloud 啟用 YouTube Data API v3，設定 OAuth 同意畫面與測試使用者，建立「網頁應用程式」OAuth 用戶端。將 Client ID 與 Client Secret 填入管理頁。公開歌單匯入用的 API key 與帳號登入各自設定。[Google OAuth 網頁流程](https://developers.google.com/identity/protocols/oauth2/web-server) · [YouTube Data API v3 帳號歌單](https://developers.google.com/youtube/v3/docs/playlists/list)

在「歌單 → 從帳號匯入」選來源，在系統瀏覽器授權後回到 Xmusic，選一份歌單。登入授權限此次匯入，服務最多暫存 15 分鐘。YouTube 列出 API 可讀取的個人歌單及喜歡的影片。匯入保留曲序及重複項，並自動檢查私人曲庫和可播放的線上錄音。點「點選版本」確認有疑義的曲目；已選版本會保留。App 關閉後可回到歌單按「繼續配對」。

## 使用播放器

在搜尋結果點「⋮ → 加入歌單」即可儲存目前這個錄音，也可以當場建立新歌單。點「加入播放佇列」會把歌曲排到最後；佇列空白時會直接播放。打開佇列點任一首，即可從那首繼續。歌單保存在已連線的 Xmusic 服務，佇列屬於目前裝置。

- **歌單**支援解壓縮後的 Spotify 個人資料 `Playlist*.json`、[Exportify](https://github.com/watsonbox/exportify) 匯出的 Spotify 歌單 CSV 及 Google Takeout「YouTube 和 YouTube Music」內含 `Video ID` 欄的各歌單 CSV。選擇單一歌單的影片清單。若 Takeout 只含 ID，點「前往原平台」辨識歌曲，再用「配對音源」搜尋私人曲庫。登入者的 LM 收藏網址本身不包含歌單資料。
- **貼上歌單**可輸入名稱並貼入多行曲目，每行用「歌手 - 歌名」或單獨歌名。公開 YouTube 或 YouTube Music 歌單可直接貼網址，先在管理頁設定 [YouTube Data API v3](https://developers.google.com/youtube/v3/docs/playlistItems/list) 金鑰。匯入後，在曲目選單點「搜尋線上版本」，先試聽，再點「使用這個版本」儲存。相同名稱的文字清單或相同 YouTube 歌單網址重匯時會更新原歌單。
- **重匯**沿用相同檔名及歌單名稱，會以匯出順序更新曲目，保留相同來源 ID 的手動配對。要保留獨立編輯的版本可另建私人歌單。
- **曲庫**搜尋歌名和歌手。歌曲選單可收藏、加入歌單或開電台。在搜尋欄輸入歌名或歌手，按 Enter 或「搜尋線上曲庫」。Xmusic 同時搜尋 Jamendo 的獨立音樂、Wikimedia Commons 的開放錄音，以及 Live Music Archive 的現場演出。結果交錯排列並標示來源，每個完整 MP3 都先檢查連線。點歌曲即可播放並接續後面的結果，無需本機檔案或私人伺服器。曲目旁的資訊按鈕可查看作者、作品來源與使用條件。底部播放列可展開佇列與進度控制。
- **驗收**先記下每份歌單的總數、可播放、待確認和缺音源數，抽查原版與現場版。用同一歌單在 Android 鎖屏播放 30 分鐘，測試耳機按鍵、來電、換曲；桌面測試最小化與系統媒體鍵。選十首種子歌，比較各十首續播的願聽比例與錯版數，一週後再評一次。

## 建置與測試

使用 Flutter 3.50.1，套件版本見 `client/pubspec.lock`。在根目錄執行 `npm test` 測試匯入、配對、電台、SQLite 同步與代理串流。Flutter 指令在 `client` 目錄執行。

```sh
flutter pub get
flutter analyze
flutter test
flutter build windows
# macOS 上執行
flutter build macos
# 安裝 Android SDK 後執行
flutter build apk
```

Windows 建置使用 Visual Studio C++ 桌面工具鏈、NuGet、Rust 與 Flutter 外掛連結支援。macOS 建置使用 Xcode。Windows 串流採用 [just_audio_media_kit 2.1.0](https://pub.dev/packages/just_audio_media_kit/versions/2.1.0)。Android 背景播放採用 Media3 1.11.1。後端使用 OpenSubsonic 的 search3 與 stream，直接回傳音源，支援 Range 請求。

[Flutter 桌面建置](https://docs.flutter.dev/platform-integration/desktop) · [OpenSubsonic search3](https://opensubsonic.netlify.app/docs/endpoints/search3/) · [Media3 背景服務](https://developer.android.com/media/media3/session/background-playback)
