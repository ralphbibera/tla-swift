# TLA Swift v0.1.0 launch video

The 22-second portrait cut is 1080 × 1350 at 30 fps. It exports as H.264 in an MP4 with 4:2:0 chroma and fast start. All of the information is on screen.

From the repository root, with Node.js 22.13+, npm, and FFmpeg:

```sh
cd launch-video
npm install --no-package-lock
npm run render
```

The render writes `tla-swift-v0.1.0-launch.mp4` into this folder. The project pins its direct dependencies. Remotion installs its Chrome for Testing browser on the first render.

| Time | Picture |
| --- | --- |
| 0:00 | Full hook on frame one. The receipt prints a second copy. |
| 0:03.2 | The exact checkout rule, `checkout.charges <= 1`. |
| 0:06 | The search branches through call orders up to the six-call bound. |
| 0:08.8 | Four calls land on the receipt. The two `finish()` calls roll the counter from zero to two. |
| 0:13.7 | Swift compiles to SIL, translates to TLA+, and runs the model check in Swift without a JVM. |
| 0:17.5 | Version, public repository URL, and credit to @aidenybai. |

The receipt and search paths are editorial illustrations of the [checkout example](../README.md#try-the-checkout-example). The checker does not yet cover Combine, async library calls such as `URLSession`, or data races between threads. The mark comes from this repository. Barlow Condensed and IBM Plex Mono are bundled under their included SIL Open Font Licenses.

Production used [Cinetic Studio](https://github.com/Leonxlnx/cinetic) for the storyboard, motion and review, and the [official Remotion skills](https://github.com/remotion-dev/skills) for the editable composition and rendering.
