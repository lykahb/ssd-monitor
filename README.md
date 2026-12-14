# SSD Monitor for macOS

SSD Monitor is a menu bar app that alerts you when a process or your Mac as a whole writes unusually large amounts of data. Use it to catch problems like a background app repeatedly rewriting a database and to identify which process is responsible.

It runs locally without administrator access or third-party dependencies. It measures disk writes across volumes. It cannot tell you how much physical wear an SSD has accumulated.

## Quick start

You'll need macOS and Swift from Xcode or the Xcode Command Line Tools. Run these commands from the repository root.

```sh
make top      # Preview the ten busiest writers over five seconds
make install  # Build the app and start monitoring now and at login
```

Allow notifications when prompted. Look for the drive icon in the menu bar. The app has no Dock icon.

To try alerts in the terminal without installing anything, run the following and stop with Ctrl-C. This example sets the combined threshold to 1 MiB in one minute. Terminal alerts are printed without saving reports or sending notifications.

```sh
make build
.build/ssd-monitor watch '60=1'
```

## Menu bar

<img src="docs/menu.png" width="291" alt="SSD Monitor showing the current write rate, total writes and five busiest processes">

*Example with real process names and simulated PIDs and write statistics.*

Click the drive icon to see three measurements. The menu refreshes each time you open it.

| Measurement | Period |
| --- | --- |
| Write rate | Average bytes per second between the last two polls, normally five seconds apart |
| Total written | Last 24 hours |
| Top five writers | Total bytes per process over the last five minutes |

While the windows fill, the labels show how much time has elapsed. Hover over a writer and click a field to copy its value. **Copy All Details** includes the executable, PID, parent and working directory when available.

The Apple logo marks an executable in a recognized macOS location whose running code satisfies Apple's `anchor apple` signing requirement. Hover over the row for details. Verification runs in the background. Processes that exit early, cannot be verified or run from other locations stay unmarked. The marker identifies the executable only. For example, a system shell can run a third-party script. All processes use the same alert thresholds.

## How it works

1. **Sample disk counters.** Every five seconds, the app lists running processes with `proc_listallpids` and reads each accessible process's cumulative `ri_diskio_byteswritten` counter with `proc_pid_rusage`. The first poll establishes a baseline. After that, the app counts positive changes and includes writes since launch for processes started between polls.
2. **Identify the writer.** The app tracks each PID together with its process start time. This keeps separate `node` instances distinct even if macOS reuses a PID. On the first observed write, it captures process details so you can investigate a writer after it exits.
3. **Maintain rolling totals.** Each poll adds new writes and subtracts samples that have aged out of each window. The menu's five-minute ranking works independently of your alert settings.
4. **Check thresholds.** The app compares both individual and combined totals with their limits. Each alert has a cooldown equal to its window. For example, after one process triggers a five-minute alert, another process can still trigger its own alert immediately. Combined and per-process alerts can fire together.

### Accuracy and storage

Protected processes, processes that start and exit between polls, and writes after a process's final poll can be missed. The app assigns each sample to the time the poll ends, so a long pause or sleep can skew the timing.

Samples, totals, process details and cooldowns stay in memory and reset on restart. Routine polling writes no sample files. When an alert fires, the app updates `~/Library/Logs/SSD Monitor/alerts.txt`, keeping the latest 100 reports. Reports include local paths and omit command-line arguments. Review them before sharing.

## Tune the thresholds

| Rolling window | Combined | Per process |
| --- | ---: | ---: |
| 5 minutes | 2 GiB | 1 GiB |
| 1 hour | 4 GiB | 2 GiB |
| 6 hours | 15 GiB | 8 GiB |

These defaults are starting points for spotting unusual workloads. Builds, downloads and backups can trigger them.

To customize the limits, pass comma-separated `seconds=MiB` pairs to the installer. Use unique windows from 5 to 86400 seconds and positive integer limits.

```sh
SSD_RULES='300=512,3600=4096' SSD_PROCESS_RULES='300=256,3600=2048' make install
```

Each variable replaces the corresponding column of defaults. The installer saves overrides in the LaunchAgent. Run `make install` with both variables unset to restore the defaults.

## Investigate a writer

Click a notification, choose **Open Alert History** in the menu, or run `make history`. Per-process alerts identify one writer. Combined alerts rank up to ten writers by bytes.

For a generic executable like `node`, check the working directory and parent first. If the process is still running, substitute its PID below. Verify the process identity because PIDs can be reused.

```sh
ps -ww -p 12345 -o pid,ppid,lstart,command
lsof -nP -p 12345
```

The command line can reveal script names and secrets. An open file is a clue, but it doesn't establish which files received writes.

## Installation and maintenance

- `make test` builds the app and runs the detector and configuration tests.
- `make install` uses [agent.sh](agent.sh) to install or update `~/Applications/SSD Monitor.app` and restart the per-user LaunchAgent at `~/Library/LaunchAgents/local.ssd-monitor.plist`.
- `launchctl print gui/$(id -u)/local.ssd-monitor` shows the agent's status. If alerts appear only in history, check **System Settings → Notifications → SSD Monitor** and Focus settings.
- `make uninstall` stops the agent and removes the installed app and LaunchAgent. Saved history remains.

## License

[MIT](LICENSE) © 2026 Borys Lykakh
