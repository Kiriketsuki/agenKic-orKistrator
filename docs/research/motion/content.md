# Immediate content versus a reveal

This separate 160-trial study tests a 110 ms cubic reveal from 45% opacity on the widget carrying the changed information. Time runs from the handler call until the content reaches full opacity and a queued row removal has committed. Each cell gives the median and full range in milliseconds over ten trials. The direct update was faster for every interaction. The shipped UI preserves the direct update for these actions.

| Interaction | Immediate, ms | Reveal, ms |
|---|---:|---:|
| agent state | 0.02 [0.02–0.23] | 116.66 [116.66–116.66] |
| counter | 0.01 [0.01–0.02] | 116.66 [116.37–116.67] |
| error | 0.04 [0.03–0.12] | 116.66 [116.66–116.67] |
| insert | 0.87 [0.80–0.93] | 116.66 [116.43–117.84] |
| loading | 0.03 [0.03–0.15] | 116.66 [116.41–116.66] |
| navigation | 0.13 [0.08–0.23] | 116.66 [116.66–116.66] |
| remove | 8.31 [7.56–8.60] | 116.66 [112.31–119.83] |
| success | 0.10 [0.09–0.20] | 116.66 [116.66–116.67] |

Reproduce with the following command. The scene prints one CONTENT row per trial and scene callback timings during the fade.

```text
godot --headless --path godot --max-fps 120 res://benchmarks/content_motion.tscn
```
