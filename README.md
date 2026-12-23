# Thread

A native macOS video editor for internal use, started from Twine. See `docs/brief.md` for what it is and `docs/plan.md` for the milestones.

## Installing

Thread needs **macOS 26 (Tahoe) or later**, on Apple silicon or Intel. It does not need Xcode: each release on the [Releases page](https://github.com/inbox-nidhinm/Thread/releases/latest) has the app as `Thread-vX.zip`, ready to run.

From Terminal, with curl:

```bash
url=$(curl -fsSL https://api.github.com/repos/inbox-nidhinm/Thread/releases/latest | grep -o 'https://[^"]*/Thread-v[^"]*\.zip' | head -1)
curl -fsSL -o /tmp/Thread.zip "$url"
ditto -x -k /tmp/Thread.zip /Applications
open /Applications/Thread.app
```

Or with the [GitHub CLI](https://cli.github.com):

```bash
gh release download --repo inbox-nidhinm/Thread --pattern 'Thread-v*.zip' --output /tmp/Thread.zip --clobber
ditto -x -k /tmp/Thread.zip /Applications
open /Applications/Thread.app
```

A copy downloaded this way opens straight away. Thread is not notarised by Apple, so a copy downloaded in a web browser is stopped the first time it opens: click Done, then open System Settings > Privacy & Security, click **Open Anyway** beside the message about Thread, and confirm. After that it opens normally.

To update, quit Thread, delete `/Applications/Thread.app` and run the same commands again. Projects live in `~/Documents/Thread Projects` and are not touched.

Stitch in Twine needs [Twine](https://github.com/inbox-nidhinm/Twine#installing) installed too.

## Building from source

Building needs macOS 26 and Xcode 26.

```bash
./make-app.sh        # builds build/Thread.app
./test.sh            # runs the unit tests
```
