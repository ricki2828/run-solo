# Run Supreme: filming storyboard for real Pixel recordings

For the filming-software workflow: record on the device, then frame in `build_studio_showcase.py`'s
phone (clips are a separate composite step, not built here). Untested: no device was attached when
this was written, so every timing below is the design intent from the motion code, not a measurement.

## Capture setup
- Pixel 8 Pro, release or profile build (never debug: it janks), Settings > Reduced motion **off**,
  battery > 50 %, Do Not Disturb on, demo-mode status bar (`adb shell settings put global sysui_demo_allowed 1`).
- `adb shell screenrecord --size 1080x2400 --bit-rate 24M --time-limit 20 /sdcard/clip.mp4`, one take per
  shot, pull with `adb pull`. 60 fps is what screenrecord gives; the motion is spring-based and reads fine.
- Account with the seeded fixture week (2 Saturday 5Ks + a 4x4 + 5 runs this week) so numbers are real and calm.
- No touch dots. One finger, deliberate. Rest 1 s before and after every move.

## Shots (each 6-10 s, loopable by trimming the rests)
| # | Shot | Do | Design intent to see |
|---|---|---|---|
| 1 | Trophy flight | Progress > BOARDS & RECORDS, tap the 5K card, hold 1 s, back | The PB figure flies from the card (44) into the hero (96) on a 320 ms fade; back reverses it |
| 2 | Spark draw-in | Cold-open the Boards tab, do not touch for 1.5 s | Last-8 bars rise left to right, 40 ms apart, then rest |
| 3 | Home collapse | Home, slow 2-second drag up 100 dp, hold, drag back | Title shrinks 1.0 to 0.72 over the first 64 dp; hero text trails the scroll at 0.15x (12 dp max); bar height never changes |
| 4 | Weekly story | Home > weekly story, no taps | Kilometres roll up from 0; seven bars grow from the baseline; "Next" fades in last |
| 5 | Verdict | Finish a 4x4 that beats the last one | Word lands at 600 ms, the "22 s/km faster" delta rolls up as the line fades in |
| 6 | Pill glide | Progress > 5K PACE / STREAK / DISTANCE, three taps 1 s apart | One pill glides; the statement re-rolls its number |

## Cuts and order for a 30 s promo
2 > 1 > 6 > 5 > 4, hard cuts on the rest frames, no music under shot 5 (the word is the beat). End card:
the feature graphic. Captions in Saira Extra Condensed, same copy as the stills.

## Reject a take if
- the frame rate drops visibly during a flight or a roll (note the device temperature, re-shoot cool);
- a number in frame is a placeholder or a real person's data;
- the cyan appears anywhere but FASTER / PB (it is earned).
