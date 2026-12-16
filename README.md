# ReadySet

Take a screenshot of your work schedule. ReadySet finds your shifts and sets your wake-up alarms.

## Folders

- `ios/` — the iPhone app (Swift). Open `ReadySet.swiftpm` in Xcode or Swift Playgrounds.
- `web/` — browser prototype and the shared schedule parser (`parser.js`)
- `tools/transit/` — turns Calgary's public bus timetable into small files the app downloads (runs daily on GitHub, published to the `transit-data` branch)
- `mock-schedules/` — sample schedules for testing
- `docs/` — notes, including the iOS code review and what's left to do

## Changing the parser

`web/parser.js` is the only copy to edit. The iPhone app uses it too.

```bash
cd web
npm install
npm run sync-ios
npm test
```

`npm run sync-ios` copies it into the app. `npm test` fails if you forget.

## Checks on every push

GitHub builds the iPhone app and runs all tests on its own Mac, so you can check Swift changes without one. See the Actions tab.

On a Mac you can run the Swift tests yourself with `cd ios && swift test`. (`ios/Package.swift` is only for these tests.)

## Try the web prototype

```bash
cd web
python -m http.server 5173 --bind 127.0.0.1
```

Then open http://localhost:5173. (`--bind 127.0.0.1` keeps other devices on your Wi-Fi from opening it.)
