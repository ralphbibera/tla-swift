# TLA Swift v0.1.0 launch video

The 23.8-second portrait cut is 1080 × 1350 at 30 fps. It exports as a fast-start MP4 with H.264 video, 4:2:0 chroma, and stereo AAC audio at 48 kHz. All of the information is on screen.

From the repository root, with Node.js 22.13+, npm, and FFmpeg:

```sh
cd launch-video
npm install --no-package-lock
npm run render
```

The render writes `tla-swift-v0.1.0-launch.mp4` into this folder. The project pins its direct dependencies. Remotion installs its Chrome for Testing browser on the first render. The render command builds the mix from the bundled music excerpt and the cue timings in `src/timing.json`.

| Time | Picture and sound |
| --- | --- |
| 0:00 | Full hook on frame one with a slam, then a whoosh and a second hit as the receipt duplicates. |
| 0:03.2 | The exact checkout rule, `checkout.charges <= 1`. |
| 0:06 | The search branches through call orders up to the six-call bound. |
| 0:08.8 | Four calls land. Both `finish()` calls click as the counter increments. The error buzz lands with the red flash at 0:11.43. |
| 0:13.7 | “Caught before your users” lands with a clean rising tone. |
| 0:15.5 | Swift compiles to SIL, translates to TLA+, and runs the model check in Swift without a JVM. |
| 0:19.3 | A resolve sound marks the version, public repository URL, and credit to @aidenybai. |

The receipt and search paths are editorial illustrations of the [checkout example](../README.md#try-the-checkout-example). The checker does not yet cover Combine, async library calls such as `URLSession`, or data races between threads. The mark comes from this repository. Barlow Condensed and IBM Plex Mono are bundled under their included SIL Open Font Licenses.

## Audio credits

The music is “High Technologic Beat Explosion” by Loyalty Freak Music, released under [CC0 1.0 Universal](https://creativecommons.org/publicdomain/zero/1.0/). The bundled excerpt starts at 0:54.405 in the original recording. The mix aligns it to the cut, shapes it for phone speakers, lowers it under the sound effects, and fades it under the end card. [Original track and license](https://freemusicarchive.org/music/Loyalty_Freak_Music/ROBOT_DANCE_/Loyalty_Freak_Music_-_ROBOT_DANCE__-_02_High_Technologic_Beat_Explosion/).

The impacts, whooshes, clicks, alarm, and resolve tones were synthesized for this launch in `audio/mix.mjs`. The master targets −14 LUFS integrated.

Production used [Cinetic Studio](https://github.com/Leonxlnx/cinetic) for the storyboard, motion, sound timing, and review, and the [official Remotion skills](https://github.com/remotion-dev/skills) for the editable composition and rendering.
