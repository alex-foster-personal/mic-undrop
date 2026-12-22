# Contributing

## Build and test

You need macOS 14 or later and the Swift toolchain (Xcode or the Command Line Tools).

```bash
./build.sh
.build/release/MicUndrop --selftest
bash tests/test_mic_undrop.sh
```

The last script reads your real audio devices and does not change them. CI does not run it, so
run it yourself before opening a pull request.

## Pull requests

- Branch from `main` and keep each pull request to one change.
- Add a selftest check for any change to a rule.
- Say what you tested on real hardware and what you did not.
- Update README.md if behaviour changes.

## Reporting a bug

Open an issue using the bug report template. It asks for your macOS version, the device and the
`--report` output. Remove any device names or IDs you consider private.

For security problems see [SECURITY.md](SECURITY.md).
