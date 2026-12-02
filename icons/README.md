# OrKi icon inventory

The title mark in `godot/assets/ui/icon.svg` supplies the pointed roof and window shapes. The UI uses a two-unit beveled outline on a 24-unit grid.

| Surface | Original representation | Custom icons |
| --- | --- | --- |
| Title menu and bridge status | Text buttons and a rotated status rectangle | seal, grimoire, quit, reporting, unknown |
| HUD and floor navigation | Three Unicode orb runes, decorative stars around the floor caption | grimoire, panels, power. The caption names the floor and edge. The hex compass, pagination dots, floor tabs and minimap continue to draw live floor geometry and counts. |
| Grimoire, agent list and provider badges | Provider names and repeated font-glyph dictionaries | sim, claude, codex, opencode, pi, gemini, openai, ollama, deepseek, unknown |
| Layout, settings and power menus | Text buttons, saved-layout star and ASCII sort arrows | quest, map, save, folder, up, down, settings, banish, restart, quit, back |
| Quest and panel controls | X marks, a printed plus, link arrows and the wax seal monogram | close, add, forward, link, seal |
| Scroll, terminal and agent context menu | Candle and quill emoji, text commands | candle, quill, send, scroll, terminal, details, copy, banish, close |
| Agent states, task slot and feedback | State names, blank-task dash and transient messages | idle, assigned, working, reporting, empty, quest, notice |
| Theme controls | Engine checkbox tiles, stepper, dropdown and submenu arrows, clear action | checked, unchecked, stepper, down, forward, close |

Character sprites, ambient particles, parchment textures and nine-patch frames are game artwork. Floor counts, class and tier names, task IDs, priorities and uptime are data labels. The terminal preserves characters received from an agent.

## Regeneration

From the repository root run `kiconmaker.py validate`, `kiconmaker.py lint`, and `kiconmaker.py build` with Python 3.11 or newer. Then run `python icons/export_masks.py` with resvg on PATH. Godot loads the white alpha masks so each control can tint its mark. Run a headless Godot import after adding or renaming an asset. The source SVGs record the individual lint waivers for acute tips and ink weight. Run `kiconmaker.py report` for the list and `kiconmaker.py sheet` for the size comparison.
