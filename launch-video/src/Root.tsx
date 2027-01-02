import { loadFont } from "@remotion/fonts";
import { Composition, staticFile } from "remotion";
import { LaunchVideo } from "./Composition";
import { fps, scenes } from "./timing.json";

void loadFont({
  family: "Barlow Condensed",
  url: staticFile("fonts/barlow-condensed-900.woff2"),
  weight: "900",
});
void loadFont({
  family: "Barlow Condensed",
  url: staticFile("fonts/barlow-condensed-700.woff2"),
  weight: "700",
});
void loadFont({
  family: "IBM Plex Mono",
  url: staticFile("fonts/ibm-plex-mono-700.woff2"),
  weight: "700",
});

export const RemotionRoot = () => (
  <Composition
    id="TLASwiftLaunch"
    component={LaunchVideo}
    durationInFrames={Object.values(scenes).reduce(
      (total, frames) => total + frames,
      0,
    )}
    fps={fps}
    width={1080}
    height={1350}
  />
);
