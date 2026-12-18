# Performance

A change made for speed posts the same bench's numbers before and after it, on the same device, in its pull request.

## The session benches

```sh
tools/bench.sh [simulator id] [all|scroll|stream|memory|idle|code|open|home]
```

builds the Debug app, installs it on the simulator (the booted one by default) and launches it with `-KettuBench`, which opens the panel gallery's computer on a generated thread with no real data (`Kettu/Bench/BenchThread.swift`): about 2,250 entries over 100 turns, most of them tool calls, each turn ending on a reply long with code, a table and maths of its own (a formula on lines of its own and six within the text, all naming the turn), the last turn still running. Each turn also has the cards of a sub-agent and of a session its agent started, every other turn a workflow step's report card, and every fourth turn opens on Kettu's report that a started session's turn ended, the one two turns on from it on a message from another session, rather than on the user's message; these rows read the summaries of the gallery's other sessions. Once the thread is drawn, and until both benches end, two of those sessions send their summaries in turn every 500 ms, as the host does while they work, and:

- **scroll** moves the thread's list 40,000 pt up from its end and back down at 30 pt a frame, from a display link, which the session screen takes for a finger's drag;
- **stream** plays the rest of the running turn into it as the host would send it, the cards of the sessions it starts and steps that start and end, each followed by the session's summary as the host sends one (20 in all), and replies 16 characters every 50 ms, while the thread follows its end. It also counts the bytes the device cache writes from the turn's start to 3 s after its end (`streamCacheBytes`; in these benches the computer has a cache of its own, in a new folder each launch, as a paired one has) and the code blocks' parses started meanwhile (`streamCodeParses`; the turn's reply has one code block).

`memory` runs on its own: it reads the app's footprint (`phys_footprint`, what iOS counts against the app's memory limit) at Home, with a session of six full-size screenshots on screen as thumbnails, back at Home, with a session whose replies name six full-size screenshots on screen as pictures, back at Home, then back at Home after each of 20 sessions of 25 turns opened from Home in turn until its live thread is drawn, and a few seconds after the last. The computer's side makes each session when it is opened, so it keeps none of what the app reads.

`idle` runs on its own too: it opens a session whose turn is over, with Ultracode on so its name's light runs in the composer, and once it settled takes the main thread's CPU time over 30 s.

`code` runs on its own as well: in a session at work it streams a reply that prints a long module, about 20 KB in one code block, 600 characters every 250 ms, as an agent prints a file, and counts the block's Tree-sitter parses started and the most that ran at once, with the main thread's and the whole app's CPU time from the reply's start to 3 s after its end. The computer has no device cache in it.

`open` saves seven sessions of 30 turns on the device, more than it keeps of one, then opens six of them from Home in turn, as a tap does, and again once their threads were let go, while the computer takes 150 ms to answer each call or batch of calls. For each tap it reports the main thread's time in the tap itself (`tapMs`), the longest frame and the frames over 33 ms in the second after it, the main thread's time drawing the saved thread (`savedThreadMs`, and of it `savedReadMs` reading its file), and the Open session and First frame intervals. It then opens the seventh, whose computer takes 3 s to answer, with the entries drawn at the tap and 2 s on (`slowOpen`), and drops and makes the connection again three times with a session open, timing each until the session is live again (`reopenMs`).

`home` shows Home with 350 made-up sessions on the computer in six projects: 240 conversations, 20 of them at work with a sub-agent each and 4 waiting for a permission, 30 sub-sessions and 60 archived ones. Home lists the projects, one row each, so their rows change as the sessions in them do. It keeps Home still for 10 s while a summary comes every 100 ms, every tenth of a waiting session, and reports the main thread's time and the calls Home made of the computer meanwhile (`homeStill`), then scrolls the list to its end and back at 30 pt a frame, when it is longer than the screen.

Each writes to `Documents/bench/latest.json` in the app's container, which the script prints: the main thread's CPU time, hitches as the time frames came late per second (a frame late by less than half a frame is not counted), the frames longer than 33 and 50 ms, the 95th percentile frame, and the views in rows laid out wider than the list while it scrolled (`wideViews`, empty when none were). On a device, launch a Debug build with `-KettuBench all` from Xcode and read the file from the app's container. `-KettuPanelThread bench` with `-KettuGallery panel` shows the same thread to scroll by hand.

## Signposts

Every build marks intervals that Instruments shows under Points of Interest (`Kettu/Common/Signposts.swift`): **Open session**, from asking the host for a session to its thread being read; **First frame**, from a tap on a session to the first frame that draws its live thread; **Apply patches**, each batch of patches applied to an open thread; **Build rows**, the thread's entries made into rows.

## MetricKit

Builds from TestFlight and the App Store keep what iOS measures for 30 days (`Kettu/Report/MetricReports.swift`): each day's launch times, hang time and exits, memory exits included, and the hangs and slow launches it caught. A problem report from the phone carries them as `metrics-*.json` and `hangs-*.json` while its performance reports switch is on. Xcode's Debug › Simulate MetricKit Payloads makes a payload in a development build.

## Baseline

| Device | Run | Bench | Main thread | Hitches | Frames over 33 / 50 ms | p95 frame |
| --- | --- | --- | --- | --- | --- | --- |
| iPhone 17 Pro simulator, iOS 26.5, 60 Hz | 1, load 20.7 → 12.8 | scroll: 50.2 s, 2,722 frames | 12.0 s | 90.6 ms/s | 174 / 19 | 33.3 ms |
| | | stream: 17.2 s, 877 frames | 5.5 s | 151.6 ms/s | 92 / 19 | 39.2 ms |
| | 2, load 20.8 → 22.7 | scroll: 51.6 s, 2,728 frames | 13.2 s | 116.7 ms/s | 235 / 24 | 35.4 ms |
| | | stream: 17.2 s, 868 frames | 5.7 s | 161.1 ms/s | 99 / 16 | 38.6 ms |
| | 3, load 22.7 → 14.2 | scroll: 52.4 s, 2,845 frames | 12.4 s | 90.0 ms/s | 174 / 16 | 33.3 ms |
| | | stream: 17.3 s, 892 frames | 5.4 s | 141.0 ms/s | 88 / 13 | 36.8 ms |
| iPhone Air | | | | | | |

The simulator's numbers are from 2026-11-26, three runs one after another of a Debug build with the bench as it is now, on a 14-inch MacBook Pro (M1 Pro, 8 cores, 16 GB, macOS 27.0.1, Xcode 27.2) that was not idle: the load average (1 min) before and after each run is beside it, and another simulator was booted throughout. Compare only with a run under like conditions. No view in a row was laid out wider than the list. The iPhone Air row waits for one to be at hand.
