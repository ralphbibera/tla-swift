import { spawnSync } from "node:child_process";
import { mkdirSync, readFileSync } from "node:fs";

const { fps, scenes, cues } = JSON.parse(
  readFileSync(new URL("../src/timing.json", import.meta.url), "utf8"),
);
const sampleRate = 48_000;
const samplesPerFrame = sampleRate / fps;
const starts = {};
let totalFrames = 0;
for (const [scene, frames] of Object.entries(scenes)) {
  starts[scene] = totalFrames;
  totalFrames += frames;
}

function ffmpeg(args, input) {
  const result = spawnSync("ffmpeg", ["-hide_banner", "-y", ...args], {
    input,
    maxBuffer: 32 * 1024 * 1024,
  });
  if (result.error) throw result.error;
  if (result.status !== 0) throw new Error(result.stderr.toString());
  return result;
}

const tau = 2 * Math.PI;
const tone = (hz, time) => Math.sin(tau * hz * time);
const sweep = (from, to, time, seconds) =>
  tone(from + ((to - from) * time) / (2 * seconds), time);
const attack = (time, seconds) => Math.min(1, time / seconds);

function slam(time, noise) {
  return (
    attack(time, 0.003) *
    (0.77 * sweep(200, 64, time, 0.16) * Math.exp(-27 * time) +
      0.25 * noise * Math.exp(-93 * time) +
      0.2 * tone(284, time) * Math.exp(-33 * time))
  );
}

function whoosh(time, noise, length) {
  const position = time / length;
  const envelope = Math.sin(Math.PI * position) ** 2 * (0.45 + position);
  const texture = sweep(1000, 165, time, length) * 0.18 + noise * 0.4;
  return envelope * texture;
}

function tick(time, noise) {
  return (
    attack(time, 0.001) *
    (0.43 * noise * Math.exp(-310 * time) +
      0.4 * tone(1780, time) * Math.exp(-135 * time) +
      0.27 * tone(928, time) * Math.exp(-77 * time))
  );
}

function errorBuzz(time, noise) {
  const signal =
    sweep(574, 303, time, 0.32) +
    0.58 * sweep(623, 335, time, 0.32) +
    0.28 * sweep(1111, 648, time, 0.32);
  const gate = 0.67 + 0.33 * tone(32, time);
  return (
    attack(time, 0.022) *
    Math.exp(-5.4 * time) *
    (0.78 * Math.tanh(2.6 * signal) * gate + 0.14 * noise)
  );
}

function resolve(time) {
  const glideTime = Math.min(time, 0.105);
  const settledTime = Math.max(0, time - 0.105);
  const phase =
    tau * ((504 + (815 * glideTime) / 0.21) * glideTime + 1319 * settledTime);
  return (
    attack(time, 0.013) *
    Math.exp(-5.8 * time) *
    (0.73 * Math.sin(phase) + 0.15 * Math.sin(phase * 2))
  );
}

const sampleCount = totalFrames * samplesPerFrame;
const soundtrack = Buffer.from(
  ffmpeg([
    "-loglevel",
    "error",
    "-i",
    "audio/technologic-excerpt.opus",
    "-af",
      "highpass=f=95,equalizer=f=900:t=o:w=2:g=2.5,lowpass=f=13000",
    "-ac",
    "2",
    "-ar",
    String(sampleRate),
    "-f",
    "f32le",
    "pipe:1",
  ]).stdout.subarray(0, sampleCount * 8),
);
if (soundtrack.length !== sampleCount * 8) {
  throw new Error("The music excerpt is shorter than the picture.");
}

const effectsLeft = new Float32Array(sampleCount);
const effectsRight = new Float32Array(sampleCount);
const ducking = new Float32Array(sampleCount).fill(1);
let noiseState = 4531;
let noiseLow = 0;

function cue(frame, length, sound, gain, pan = 0, musicFloor = 0.58) {
  const start = frame * samplesPerFrame;
  const lengthInSamples = Math.round(length * sampleRate);
  const leftGain = gain * Math.sqrt((1 - pan) / 2);
  const rightGain = gain * Math.sqrt((1 + pan) / 2);
  const leadSamples = Math.min(start, Math.round(0.022 * sampleRate));
  const tailSamples = Math.round(0.14 * sampleRate);

  for (
    let offset = -leadSamples;
    offset < lengthInSamples + tailSamples;
    offset++
  ) {
    const index = start + offset;
    if (index >= sampleCount) break;
    if (offset < 0 || offset >= lengthInSamples) {
      const progress =
        offset < 0
          ? 1 + offset / leadSamples
          : 1 - (offset - lengthInSamples) / tailSamples;
      ducking[index] = Math.min(
        ducking[index],
        1 - (1 - musicFloor) * progress,
      );
      continue;
    }
    noiseState = (Math.imul(1664525, noiseState) + 1013904223) >>> 0;
    const whiteNoise = (noiseState / 0x1_0000_0000) * 2 - 1;
    noiseLow += 0.3 * (whiteNoise - noiseLow);
    const noise = 0.7 * (whiteNoise - noiseLow) + 0.3 * noiseLow;
    const time = offset / sampleRate;
    const fade = Math.min(1, (length - time) / 0.026);
    const sample = sound(time, noise, length) * fade;
    effectsLeft[index] += sample * leftGain;
    effectsRight[index] += sample * rightGain;
    ducking[index] = Math.min(ducking[index], musicFloor);
  }
}

cue(0, 0.21, slam, 0.89);
cue(cues.receiptCopy - 6, 0.34, whoosh, 0.93, 0.25);
cue(cues.receiptCopy, 0.22, slam, 0.63, 0.13);
cue(cues.receiptTear - 5, 0.3, whoosh, 1.05, -0.32);
cue(starts.rule, 0.18, slam, 0.46);
cue(starts.search - 4, 0.25, whoosh, 0.67, 0.19, 0.76);
cue(starts.trace - 4, 0.24, whoosh, 0.72, -0.16, 0.74);
cue(starts.trace + cues.firstCharge, 0.11, tick, 0.88, -0.11);
cue(starts.trace + cues.secondCharge, 0.12, tick, 1.03, 0.11);
cue(
  starts.trace + cues.secondCharge + cues.violationDelay,
  0.47,
  errorBuzz,
  0.81,
  0,
  0.31,
);
cue(starts.caught, 0.71, resolve, 0.67, 0, 0.5);
cue(starts.pipeline - 3, 0.23, whoosh, 0.58, 0.2, 0.77);
cue(starts.release, 0.96, resolve, 0.79, 0, 0.5);

for (let index = 0; index < sampleCount; index++) {
  const remaining = (sampleCount - index) / sampleRate;
  const fadeOut = Math.min(1, remaining / 0.78) ** 1.3;
  const fadeIn = Math.min(1, index / (0.006 * sampleRate));
  const musicGain = 0.62 * ducking[index] * fadeOut * fadeIn;
  const byteOffset = index * 8;
  soundtrack.writeFloatLE(
    soundtrack.readFloatLE(byteOffset) * musicGain + effectsLeft[index],
    byteOffset,
  );
  soundtrack.writeFloatLE(
    soundtrack.readFloatLE(byteOffset + 4) * musicGain + effectsRight[index],
    byteOffset + 4,
  );
}

mkdirSync("out", { recursive: true });
const raw = [
  "-f",
  "f32le",
  "-ar",
  String(sampleRate),
  "-ac",
  "2",
  "-i",
  "pipe:0",
];
const target = "loudnorm=I=-14:TP=-1.6:LRA=8";
const measurement = ffmpeg(
  [...raw, "-af", `${target}:print_format=json`, "-f", "null", "-"],
  soundtrack,
).stderr.toString();
const stats = JSON.parse(
  measurement.slice(
    measurement.lastIndexOf("{"),
    measurement.lastIndexOf("}") + 1,
  ),
);
const correction = [
  `measured_I=${stats.input_i}`,
  `measured_TP=${stats.input_tp}`,
  `measured_LRA=${stats.input_lra}`,
  `measured_thresh=${stats.input_thresh}`,
  `offset=${stats.target_offset}`,
  "linear=true",
].join(":");
ffmpeg(
  [
    ...raw,
    "-loglevel",
    "error",
    "-af",
    `${target}:${correction}`,
    "-ar",
    String(sampleRate),
    "-c:a",
    "pcm_s24le",
    "out/launch-audio.wav",
  ],
  soundtrack,
);
