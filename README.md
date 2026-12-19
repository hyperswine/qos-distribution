# QOS Main distribution

The apps a new QOS Main disk is given. The SDK ships no apps: each lives in
its own repository and is built with the SDK like any other app. This
repository lists which apps, at which commits, and makes a disk with them.

| App | Repository |
| --- | --- |
| Clock | [qos-clock](https://github.com/hyperswine/qos-clock) |
| Files | [qos-files](https://github.com/hyperswine/qos-files) |
| Editor | [qos-editor](https://github.com/hyperswine/qos-editor) |
| Terminal | [qos-terminal](https://github.com/hyperswine/qos-terminal) |
| Logs | [qos-logs](https://github.com/hyperswine/qos-logs) |
| Disk | [qos-disk](https://github.com/hyperswine/qos-disk) |

## Making a disk

Needs `fpr` (0.23.0 or later, for `fpr sol`), `git`, and the SDK named in
`distribution.toml` installed with `qosmeta` (macOS ARM64 for now).

    fpr sol disk.sol main.disk
    qos run main.disk

`disk.sol` clones each app into `~/.cache/qos-distribution/src/ID` (reused
next time), checks out its pinned commit, builds it with that SDK's
`qos build`, and adds it to a new disk as `/apps/ID.qa`. It checks that each
app built is the id and version the manifest pins, builds every app before
it makes the disk, and leaves no disk behind when anything fails. It prints
each app's commit and the sha256 of its `.qa`; the builds are reproducible,
so the same manifest gives the same archives. `--size MIB` sets the disk's
size (default 32), `--manifest FILE` reads another manifest.

## Moving an app on

    fpr sol disk.sol status

lists each pin and whether it is its repository's main. To take a newer
commit, put it in the app's `rev` (the full 40-digit hash) and its
`qos.toml` version in `version`. When an app needs a newer SDK, raise
`sdk` too: every app must build with it.
