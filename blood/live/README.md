# Live force screen for macOS

A trial of the Flutter app's Live tab in Blood: connects to a Crimpdeq, shows the force of the last
15 s with the highest one, and splits it into attempts. [`ui`](https://github.com/anomalyco/blood/tree/v0.0.25/pkg/ui)
draws it, [`bleed`](https://github.com/RaulSimpetru/bleed) 0.6.2 reads the device over Bluetooth, and
the core in `..` decodes and analyzes the samples.

**Not tried with a Crimpdeq yet**, only with the simulated one.

```sh
live/bundle.sh                                              # from blood/, needs the Xcode command line tools
open ".ports/Crimpdeq Live.app"                             # asks for Bluetooth on the first scan
open ".ports/Crimpdeq Live.app" --args --simulate           # without a device
```

| File              | Contents                                                              |
| ----------------- | --------------------------------------------------------------------- |
| `session.blood`   | What the screen shows, and how requests and notifications change it   |
| `device.blood`    | Scan, connection and commands with `bleed`                            |
| `simulator.blood` | A simulated Crimpdeq, which sends the frames that the firmware sends  |
| `screen.blood`, `graph.blood` | The drawing                                               |
| `main.blood`      | The window, and what connects the parts                               |
| `preview.blood`   | Renders each state of the screen to a PNG, without a window           |

```sh
blood build live.preview.main -o .ports/live-preview
.ports/live-preview recording --headless-render out.png --frames 3   # or idle, scan, finished, lost
```

## Limits

- The window stops responding while it connects, for up to 10 s when the device is gone, and while
  macOS asks for the Bluetooth permission. `bleed`'s calls wait, and Blood does not let them run on
  another thread, as `bleed` does not mark its system bindings as thread-safe.
- Of the Live tab, it does not save or export recordings, graph a finished one, reconnect to the last
  device, or keep the screen on. The hold threshold is always the default, and the colors are dark.
- The bundle is signed for the Mac that builds it, so it cannot be given to others.
