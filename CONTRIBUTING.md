# Contributing

Thanks for helping. Issues and pull requests in English or Turkish are welcome.

## Most useful right now
- **Device reports.** Only the Intuos Pro M (PTK-670) with Pro Pen 3 has been tested end to end.
  If you own another tablet, open a *Device report* issue: say what works, what doesn't,
  and whether the ExpressKey labels in the 3D view match the keys you press.
- **Driver versions.** Note your Wacom driver version and macOS version in every report.

## Development
```bash
swift test          # CompanionCore unit tests (no tablet needed)
./build-app.sh      # builds and signs build/Pro Tablet Center.app
```
- Keep UI-free logic in `Sources/CompanionCore` and cover it with tests.
- Turkish is the source language of UI strings. After adding text, run
  `python3 Localization/extract.py` and add English translations to `Localization/en_overrides.json`.
- Never commit signing identities, certificates or personal paths.

## Safety
The app edits Wacom's preference file only through `WacomPrefsWriter`, which backs it up first and
verifies the result. Changes to that path need a description of how you tested them.
