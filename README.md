# Wallpaper Changer for Mac · Обои

**EN** · A tiny menu-bar app for macOS that changes your desktop wallpaper by itself, using free stock photos on the topics you choose.
**RU** · Небольшое приложение в строке меню macOS: само меняет обои на фото со стоков по выбранным темам.

Swift + AppKit (menu) + SwiftUI (settings), built with plain `swiftc`, no Xcode project needed. Apple Silicon.

## Features / Возможности
- Topics of your choice (+ your own keywords, in English) / Свои темы и слова
- Sources without a key: Wikimedia Featured pictures, Wallhaven, NASA (space only). Pixabay works with your own free API key / Источники без ключа; Pixabay — по своему ключу
- Schedule: hourly, daily, weekly or manual; catches up after the Mac wakes up / Расписание: час, день, неделя, вручную
- Photo author shown in the menu (click opens the photo page); "Save to Favorites" / Автор фото и «Сохранить в Избранное»
- Only landscape photos, no repeats, resized to your screen / Только горизонтальные, без повторов, под размер экрана
- Several monitors and desktops (Spaces) supported / Несколько мониторов и рабочих столов

## Build / Сборка
Requires macOS 14+ and Xcode Command Line Tools (`xcode-select --install`).

```bash
./build.sh
```

Builds `build/Обои.app`, signs it ad-hoc and copies it to `/Applications`. Open it, then use the 🖼 icon in the menu bar → "Settings…".
Because the signature is ad-hoc, on first launch macOS may ask you to confirm: right-click the app → Open.

## Where things live / Где что лежит
- Photos / Фото: `~/Pictures/Обои/` (latest N kept, old ones are removed / хранятся последние N)
- Favorites / Избранное: `~/Pictures/Обои/Избранное/` (with a .txt with the author and link)
- Log / Лог: `~/Library/Logs/Oboi.log`

Quick test, change wallpaper right away / Проверка со сменой сразу: `open -a /Applications/Обои.app --args --change-now`

## Credits
Photos come from third-party sources; each photo keeps its author and link. Please respect the licenses of the sources you enable.

## License
[MIT](LICENSE)
