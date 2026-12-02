# Interaction motion in the tower

The short profile gives frequent controls a 70 ms tint transition. An undock pulse takes two 110 ms phases. A panel or flyout arrives in 160 ms. A floor turn takes 240 ms, with the desks changing faces at its midpoint. The comparison profile uses 100, 160, 220 and 360 ms respectively. Both use a cubic ease-out for arrival and a back ease-out for elastic follow-through. An orb press compresses its drawn radius immediately. Releasing it restores the silhouette.

## Measurements and selection

The 840-trial profile comparison covers 21 interactions, two duration profiles and both motion settings. The short profile reduced median hover settling from 100.0 to 75.0 ms, panel reveal from 223.6 to 165.2 ms, and floor rotation from 365.3 to 240.3 ms. The immediate state updates completed in the input callback or on the next frame. The table includes the range across trials and the median and 95th-percentile scene callback spans. [Profile measurements](measurements.md)

A further 160 trials compared immediate updates against fading in the changed content. Error text reached full opacity in 0.04 ms with the immediate update and 116.66 ms with the reveal. Row removal completed in 8.31 ms and 116.66 ms respectively. These results favored keeping text, membership and counter changes immediate. [Content feedback experiment](content.md)

## Design evidence

- IBM distinguishes frequent productive actions from occasional expressive ones. It recommends deceleration for arrivals and matching duration to the distance and size of a change. This informed the separate tint, reveal and travel timings. [Carbon motion](https://carbondesignsystem.com/elements/motion/overview/)
- A spring's damping determines overshoot. A near-critically damped response suits a drag target that needs to arrive predictably. The existing orb spring uses stiffness 220 and damping 28 with unit mass, for a damping ratio of about 0.94. Orb flight also has a separate glide solver. [Apple, Animate with springs](https://developer.apple.com/videos/play/wwdc2023/10158/)
- Nijman's game-feel demonstration builds feedback around the moment an action lands. The orb compresses under the held pointer as anticipation. Release and docking supply the follow-through. Commands dispatch independently of the artwork. [Dutch Game Garden, The Art of Screenshake](https://www.youtube.com/watch?v=AJdEqssNZ-U)
- W3C describes disabling interaction-triggered movement for people sensitive to motion. Set **Project Settings → accessibility/motion/reduced** to suppress or shorten the positional effects. The notice still holds for 1.2 seconds so its text remains readable. [W3C, Animation from Interactions](https://www.w3.org/WAI/WCAG22/Understanding/animation-from-interactions.html)
- Input sampling, presentation order and the display contribute separately to perceived latency. These tests time scene changes on the CPU. Physical input devices, rendering and scanout require a displayed build. [Android Developers, Frame Pacing](https://developer.android.com/games/sdk/frame-pacing)

## Scene audit

| Surface | Feedback and probe |
|---|---|
| Title | Menu traversal transfers native focus and updates the highlighted entry. Enter starts a travel-duration fade. The benchmark steps the menu. |
| Main tower and backdrop | Floor selection couples camera travel to floor scale and opacity. Edge navigation turns the prism while the desk carousel changes sides. Reduced motion anchors the backdrop layers and stops cloud drift. The benchmark observes the prism angle. |
| Orb flyouts and context actions | A press compresses the drawn icon. Hover, focus and press tint native buttons, including dynamically mounted icon buttons. Opening reveals the selected flyout while the row spreads. Closing hides the flyout immediately while the row docks. Replacing a reveal cancels its tween. A toast displays the message immediately, holds it, then fades. |
| Panel shell | Materialization and undock use a short overshoot. Closing removes the panel from the registry immediately. Dock, fullscreen, dimmer and scroll navigation share the duration policy. The tests drive materialize, undock and close. |
| Quest board | Switching tabs reveals the corresponding form. List insertion updates the container immediately. Removal queues the node for deletion on the engine's normal frame boundary. Submission disables the seals and shows pending text. Success and rejection update the text and notice icon in the response handler. Benchmarks feed a local bridge stub and synthetic replies. |
| Spell scroll | Reopening the scroll animates scale and opacity together. Reduced motion also disables the parchment flutter shader. The benchmark samples the unroll opacity. |
| Terminal | Input and output use existing direct text updates. Agent state changes update the caption and the new icon in the same callback. A PTY session is unnecessary for this probe. |
| Agent, floating rune and status overlay | Spawn combines fade, vertical arrival and scale. Despawn and output rune expiry fade away. Working, idle and reporting retain distinct state artwork. Uptime uses a direct label update, preserving counter legibility. The probes observe spawn alpha, terminal state and uptime. |

The repository has eleven scene files, including reusable components. All eleven were instantiated headlessly. The interactive probes sample representative properties. They do not exercise live backend requests, display presentation or every menu command end to end.

## Reproduce

Run Python with the Godot 4.5.1 executable and an empty output directory:

```text
python godot/benchmarks/compare.py PATH_TO_GODOT OUTPUT_DIRECTORY
```

The runner copies the project to a temporary directory, caps the Godot worker pool at two, imports assets and exercises each candidate at a maximum of 120 process frames per second. Each interaction runs ten times under each profile and motion preference. The output contains the raw frame logs and the measurements table. Each sample records elapsed wall time, Godot process and physics monitors, and the last measured scene callback spans in microseconds. Physics may run less frequently than idle processing, so successive samples can share a physics span. The spans exclude later engine, GPU and presentation work.

First change starts at viewport event injection for hover and press, and at the handler call for scripted actions. Settle is the last observed property change inside the sampling window. The close-panel probe observes registry removal. The flyout close probe observes visibility and completion of the docking tween because decorative idle bob continues afterward. A static entry means the reduced-motion action kept the sampled property at its final value. Timing includes script and measurement overhead. The two profiles compare responsiveness; no user-preference study was conducted.

## Defects found while testing

- Reparenting controls reconnected six signals. Registration now checks each connection before adding it.
- An acceptance response could select item zero on an empty floor picker. The fallback now checks the item count.
- Rapid flyout switches could leave multiple reveal tweens writing the same host position. A new reveal cancels the previous tween.
- The docked bob initially kept the reduced-motion position changing after the dock tween ended. Docked orbs now stay still with reduced motion enabled.
- Headless Movie Maker reached the dummy texture store, reported a null texture from `texture_2d_get`, and crashed with signal 11. The shared desktop's GPU was reserved. No video clips were produced.
