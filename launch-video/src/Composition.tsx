import type { CSSProperties, ReactNode } from "react";
import { TransitionSeries } from "@remotion/transitions";
import {
  AbsoluteFill,
  Easing,
  Img,
  Interactive,
  interpolate,
  interpolateColors,
  staticFile,
  useCurrentFrame,
} from "remotion";
import { cues, scenes } from "./timing.json";

const ink = "#19142a";
const paper = "#fff5df";
const lime = "#dfff45";
const pink = "#ff669d";
const violet = "#b5a5ff";
const display = "Barlow Condensed, sans-serif";
const mono = "IBM Plex Mono, monospace";

const clamp = { extrapolateLeft: "clamp", extrapolateRight: "clamp" } as const;
const easeOut = Easing.bezier(0.16, 1, 0.3, 1);
const snap = Easing.bezier(0.74, 0, 0.22, 1);
const box = (left: number, top: number, width?: number): CSSProperties => ({
  position: "absolute",
  left,
  top,
  width,
});

function Stage({
  background,
  color = ink,
  children,
}: {
  background: string;
  color?: string;
  children: ReactNode;
}) {
  return (
    <AbsoluteFill
      style={{
        overflow: "hidden",
        backgroundColor: background,
        color,
        fontFamily: display,
        fontWeight: 900,
        lineHeight: 0.9,
      }}
    >
      {children}
    </AbsoluteFill>
  );
}

function Barcode({ style }: { style: CSSProperties }) {
  const bars = [5, 12, 6, 20, 8, 5, 15, 9, 22, 6, 12, 5, 7, 15, 11, 4, 18, 8];
  return (
    <div
      aria-hidden
      style={{
        display: "flex",
        alignItems: "end",
        gap: 5,
        height: 56,
        ...style,
      }}
    >
      {bars.map((width, index) => (
        <div
          key={index}
          style={{
            width,
            height: index % 4 === 0 ? "100%" : "75%",
            background: "currentColor",
          }}
        />
      ))}
    </div>
  );
}

function Receipt({
  copy,
  style,
  children,
}: {
  copy?: boolean;
  style: CSSProperties;
  children?: ReactNode;
}) {
  return (
    <div
      style={{
        boxSizing: "border-box",
        background: copy ? pink : paper,
        clipPath:
          "polygon(0 0,100% 0,100% 93%, 97% 100%,94% 93%,91% 100%,88% 93%,85% 100%,82% 93%,79% 100%,76% 93%,73% 100%,70% 93%,67% 100%,64% 93%,61% 100%,58% 93%,55% 100%,52% 93%,49% 100%,46% 93%,43% 100%,40% 93%,37% 100%,34% 93%,31% 100%,28% 93%,25% 100%,22% 93%,19% 100%,16% 93%,13% 100%,10% 93%,7% 100%,4% 93%,0 100%)",
        ...style,
      }}
    >
      {children}
    </div>
  );
}

function Hook() {
  const frame = useCurrentFrame();
  const duplicate = interpolate(
    frame,
    [8, cues.receiptCopy, 32],
    [0, 1.09, 1],
    {
      ...clamp,
      easing: [easeOut, Easing.out(Easing.quad)],
    },
  );
  const tear = interpolate(frame, [cues.receiptTear - 7, scenes.hook], [0, 1], {
    ...clamp,
    easing: snap,
  });

  return (
    <Stage background={lime}>
      <div style={box(86, 107)}>
        <Barcode style={{}} />
      </div>
      <Interactive.Div
        name="Opening hook"
        style={{
          position: "absolute",
          left: 83,
          top: 204,
          width: 916,
          lineHeight: 0.84,
          letterSpacing: -2,
        }}
      >
        <div style={{ fontSize: 171 }}>your swift</div>
        <div style={{ fontSize: 170 }}>checkout can</div>
        <div style={{ fontSize: 118, marginTop: 10 }}>charge a customer</div>
      </Interactive.Div>
      <Receipt
        copy
        style={{
          ...box(126, 699, 785),
          height: 414,
          translate: `${duplicate * 59 + tear * 710}px ${duplicate * 125}px`,
          rotate: `${-5 + duplicate * 13}deg`,
        }}
      >
        <Barcode
          style={{ ...box(467, 311), scale: "0.82", transformOrigin: "left" }}
        />
      </Receipt>
      <Receipt
        style={{
          ...box(105, 696, 782),
          height: 398,
          translate: `${-tear * 1060}px ${tear * 83}px`,
          rotate: `${-5 - tear * 9}deg`,
        }}
      >
        <Interactive.Div
          name="Twice"
          style={{
            position: "absolute",
            left: 31,
            top: -3,
            fontSize: 345,
            lineHeight: 0.82,
            letterSpacing: -11,
          }}
        >
          twice
        </Interactive.Div>
        <div
          style={{ ...box(35, 301, 701), borderTop: "6px dashed currentColor" }}
        />
        <Barcode
          style={{ ...box(37, 320), scale: "0.7", transformOrigin: "left top" }}
        />
      </Receipt>
    </Stage>
  );
}

function Rule() {
  const frame = useCurrentFrame();
  return (
    <Stage background={paper}>
      <Interactive.Div
        name="Checkout rule headline"
        style={{
          position: "absolute",
          left: 82,
          top: 188,
          fontSize: 187,
          lineHeight: 0.81,
          letterSpacing: -3,
        }}
      >
        Charge
        <br />
        at most once.
      </Interactive.Div>
      <div
        style={{
          ...box(81, 619, 918),
          height: 416,
          backgroundColor: ink,
          color: paper,
          rotate: "-3deg",
          boxShadow: `13px 18px 0 ${violet}`,
          translate: interpolate(frame, [0, 12], ["0px 132px", "0px 0px"], {
            ...clamp,
            easing: easeOut,
          }),
        }}
      >
        <Interactive.Div
          name="Invariant name"
          style={{
            position: "absolute",
            left: 42,
            top: 53,
            fontSize: 79,
            color: "#dfff45",
          }}
        >
          chargesOnce
        </Interactive.Div>
        <div
          style={{ ...box(42, 159, 832), borderTop: "4px dashed #fff5df88" }}
        />
        <Interactive.Div
          name="Exact Swift expression"
          style={{
            position: "absolute",
            left: 42,
            top: 216,
            color: "#fff5df",
            fontFamily: "IBM Plex Mono, monospace",
            fontSize: 63,
            fontWeight: 700,
            whiteSpace: "nowrap",
          }}
        >
          checkout.charges <span style={{ color: lime }}>&lt;= 1</span>
        </Interactive.Div>
        <Barcode
          style={{
            ...box(42, 325),
            scale: "0.74",
            transformOrigin: "left top",
          }}
        />
      </div>
      <div
        aria-hidden
        style={{
          ...box(0, 0, 1080),
          height: 1350,
          background: ink,
          translate: interpolate(frame, [75, 84], ["0px 1350px", "0px 0px"], {
            ...clamp,
            easing: snap,
          }),
        }}
      />
    </Stage>
  );
}

const routes = [
  "M84 783H190L300 672H445L568 564H754L987 541",
  "M84 783H190L300 672H445L568 780H724L987 688",
  "M84 783H190L300 783H445L568 668H724L987 790",
  "M84 783H190L300 783H445L568 884H724L987 873",
  "M84 783H190L300 895H445L568 780H724L987 960",
  "M84 783H190L300 895H445L568 992H724L987 1050",
];

function SearchPaths() {
  const frame = useCurrentFrame();
  const handoff = interpolate(frame, [65, 83], [0, 1], {
    ...clamp,
    easing: easeOut,
  });
  return (
    <svg
      width="1080"
      height="1350"
      style={{ position: "absolute", inset: 0 }}
      aria-hidden
    >
      {routes.map((route, index) => {
        const progress = interpolate(
          frame,
          [3 + index * 3, 42 + index * 3],
          [0, 1],
          {
            ...clamp,
            easing: easeOut,
          },
        );
        return (
          <path
            key={route}
            d={route}
            pathLength="1"
            fill="none"
            stroke={index === 2 ? lime : violet}
            strokeWidth={index === 2 ? 15 : 8}
            opacity={index === 2 ? 1 : 0.58 * (1 - handoff)}
            strokeLinecap="round"
            strokeLinejoin="round"
            strokeDasharray="1 1"
            strokeDashoffset={1 - progress}
          />
        );
      })}
      <circle cx="85" cy="783" r="15" fill={lime} />
      <circle
        cx={987 - handoff * 868}
        cy={790 - handoff * 295}
        r={12 + handoff * 3}
        fill={lime}
        opacity={interpolate(frame, [29, 41], [0, 1], clamp)}
      />
    </svg>
  );
}

function Search() {
  const frame = useCurrentFrame();
  return (
    <Stage background={ink} color={paper}>
      <SearchPaths />
      <div
        style={{
          opacity: interpolate(frame, [68, 82], [1, 0], clamp),
        }}
      >
        <Interactive.Div
          name="Checkout search tool"
          style={{
            position: "absolute",
            left: 89,
            top: 127,
            color: "#b5a5ff",
            fontSize: 72,
            fontWeight: 700,
          }}
        >
          TLA Swift searches
        </Interactive.Div>
        <Interactive.Div
          name="What the checkout search tries"
          style={{
            position: "absolute",
            left: 83,
            top: 222,
            fontSize: 167,
            lineHeight: 0.83,
            letterSpacing: -3,
          }}
        >
          Every order<span style={{ color: lime }}>.</span>
        </Interactive.Div>
        <Interactive.Div
          name="Checkout search bound"
          style={{
            position: "absolute",
            left: 88,
            top: 377,
            fontSize: 113,
          }}
        >
          Up to <span style={{ color: lime }}>6</span> calls.
        </Interactive.Div>
      </div>
    </Stage>
  );
}

const calls = [
  { label: "pay()", at: 9, color: violet },
  { label: "finish()", at: cues.firstCharge, color: paper },
  { label: "pay()", at: 53, color: violet },
  { label: "finish()", at: cues.secondCharge, color: pink },
];

function ChargeCounter() {
  const frame = useCurrentFrame();
  const firstCharge = calls[1].at;
  const secondCharge = calls[3].at;
  const count = frame < firstCharge ? 0 : frame < secondCharge ? 1 : 2;
  const arrival = count === 1 ? firstCharge : secondCharge;
  const scroll =
    count === 0
      ? 0
      : interpolate(frame, [arrival, arrival + 8], [345, 0], {
          ...clamp,
          easing: easeOut,
        });
  return (
    <div style={{ ...box(631, 440, 339), textAlign: "center" }}>
      <div
        style={{
          margin: "0 auto",
          width: 305,
          height: 345,
          overflow: "hidden",
          borderTop: `6px solid ${ink}`,
          borderBottom: `6px solid ${ink}`,
          backgroundColor: count === 2 ? pink : lime,
          color: ink,
          fontSize: 346,
          lineHeight: 0.89,
        }}
      >
        <div style={{ height: 345, translate: `0px ${scroll}px` }}>
          {scroll > 0 && <div style={box(0, -345, 305)}>{count - 1}</div>}
          {count}
        </div>
      </div>
      <div style={{ marginTop: 20, fontSize: 76 }}>charges</div>
    </div>
  );
}

function Trace() {
  const frame = useCurrentFrame();
  const failedAt = calls[3].at;
  const flashAt = failedAt + cues.violationDelay;
  const rip = interpolate(frame, [143, 147], [0, 1], {
    ...clamp,
    easing: snap,
  });
  return (
    <Stage
      background={interpolateColors(
        frame,
        [flashAt - 1, flashAt, flashAt + 2, flashAt + 9],
        [ink, "#b71935", "#b71935", ink],
      )}
      color={paper}
    >
      <Interactive.Div
        name="Trace headline"
        style={{
          position: "absolute",
          left: 84,
          top: 131,
          fontSize: 116,
          letterSpacing: -1,
        }}
      >
        The failing order
      </Interactive.Div>
      <div
        style={{
          ...box(80, 295, 920),
          height: 940,
          color: ink,
          background: paper,
          clipPath:
            "polygon(0 0,100% 0,100% 100%,97% 98%,94% 100%,91% 98%,88% 100%,85% 98%,82% 100%,79% 98%,76% 100%,73% 98%,70% 100%,67% 98%,64% 100%,61% 98%,58% 100%,55% 98%,52% 100%,49% 98%,46% 100%,43% 98%,40% 100%,37% 98%,34% 100%,31% 98%,28% 100%,25% 98%,22% 100%,19% 98%,16% 100%,13% 98%,10% 100%,7% 98%,4% 100%,0 98%)",
          translate: interpolate(frame, [0, 9], ["0px 72px", "0px 0px"], {
            ...clamp,
            easing: easeOut,
          }),
        }}
      >
        <div
          style={{ ...box(30, 27, 860), borderTop: "5px dashed currentColor" }}
        />
        <Barcode
          style={{ ...box(38, 76), scale: "0.75", transformOrigin: "left top" }}
        />
      </div>
      <div
        style={{
          translate: interpolate(frame, [0, 9], ["0px 72px", "0px 0px"], {
            ...clamp,
            easing: easeOut,
          }),
        }}
      >
        <div style={{ ...box(116, 442, 480), height: 475, color: ink }}>
          <div
            aria-hidden
            style={{
              ...box(1, 50),
              width: 4,
              height: 344,
              background: "#19142a53",
            }}
          />
          {calls.map((call, index) => {
            const entry = interpolate(frame, [call.at, call.at + 8], [0, 1], {
              ...clamp,
              easing: easeOut,
            });
            return (
              <div
                key={call.at}
                style={{
                  ...box(30, index * 111, 435),
                  height: 96,
                  opacity: entry,
                  translate: `${(1 - entry) * 110}px 0px`,
                  background: call.color,
                  border: `5px solid ${ink}`,
                  boxSizing: "border-box",
                  display: "flex",
                  alignItems: "center",
                  paddingLeft: 24,
                  fontSize: 74,
                  fontFamily: mono,
                  fontWeight: 700,
                  lineHeight: 1,
                  letterSpacing: -3,
                }}
              >
                <div
                  style={{
                    position: "absolute",
                    left: -39,
                    top: 36,
                    width: 19,
                    height: 19,
                    borderRadius: "50%",
                    background: ink,
                  }}
                />
                {call.label}
              </div>
            );
          })}
        </div>
        <div style={{ color: ink }}>
          <ChargeCounter />
        </div>
        <Interactive.Div
          name="Invariant violation"
          style={{
            position: "absolute",
            left: 112,
            top: 1012,
            width: 856,
            boxSizing: "border-box",
            padding: "20px 15px 23px",
            backgroundColor: "#ff669d",
            border: "6px solid #19142a",
            color: "#19142a",
            fontSize: 88,
            textAlign: "center",
            whiteSpace: "nowrap",
            opacity: interpolate(
              frame,
              [failedAt + 1, failedAt + 4],
              [0, 1],
              clamp,
            ),
            rotate: interpolate(
              frame,
              [failedAt + 1, failedAt + 12],
              ["-7deg", "-2deg"],
              {
                ...clamp,
                easing: easeOut,
              },
            ),
            scale: interpolate(
              frame,
              [failedAt + 1, failedAt + 5, failedAt + 12],
              [1.14, 0.98, 1],
              clamp,
            ),
          }}
        >
          chargesOnce violated
        </Interactive.Div>
      </div>
      <div
        aria-hidden
        style={{
          ...box(0, 0, 1080),
          height: 1350,
          background: violet,
          clipPath: `polygon(0 0, 100% 0, 100% ${rip * 101}%, 0 ${Math.max(0, rip * 108 - 7)}%)`,
        }}
      />
    </Stage>
  );
}

function Caught() {
  const frame = useCurrentFrame();
  return (
    <Stage background={violet}>
      <div
        style={{
          ...box(82, 217, 916),
          height: 882,
          background: lime,
          border: `7px solid ${ink}`,
          boxSizing: "border-box",
          boxShadow: `16px 20px 0 ${ink}`,
          rotate: interpolate(frame, [0, 12], ["-5deg", "-3deg"], {
            ...clamp,
            easing: easeOut,
          }),
        }}
      >
        <div
          style={{ ...box(48, 66, 807), borderTop: "5px dashed currentColor" }}
        />
        <svg
          aria-hidden
          viewBox="0 0 176 137"
          width={176}
          height={137}
          style={box(55, 124)}
        >
          <path
            d="M13 69L61 117L163 15"
            pathLength={1}
            fill="none"
            stroke="currentColor"
            strokeWidth={23}
            strokeLinecap="square"
            strokeDasharray={1}
            strokeDashoffset={interpolate(frame, [0, 10], [1, 0], {
              ...clamp,
              easing: easeOut,
            })}
          />
        </svg>
        <Interactive.Div
          name="Caught before your users"
          style={{
            position: "absolute",
            left: 47,
            top: 298,
            fontSize: 148,
            lineHeight: 0.86,
            letterSpacing: -2,
          }}
        >
          Caught before
          <br />
          your users.
        </Interactive.Div>
        <Barcode style={box(52, 729)} />
      </div>
    </Stage>
  );
}

function Pipeline() {
  const frame = useCurrentFrame();
  return (
    <Stage background={violet}>
      <Interactive.Div
        name="Pipeline headline"
        style={{
          position: "absolute",
          left: 87,
          top: 118,
          fontSize: 122,
          letterSpacing: -2,
        }}
      >
        From Swift code
      </Interactive.Div>
      <div style={{ ...box(84, 322, 912), height: 489 }}>
        <div
          aria-hidden
          style={{
            ...box(753, 137, 38),
            height: 124,
            background: ink,
            clipPath:
              "polygon(37% 0,63% 0,63% 78%,100% 78%,50% 100%,0 78%,37% 78%)",
            scale: `1 ${interpolate(frame, [23, 42], [0, 1], { ...clamp, easing: easeOut })}`,
            transformOrigin: "center top",
          }}
        />
        <div
          style={{
            display: "flex",
            gap: 12,
            alignItems: "center",
            whiteSpace: "nowrap",
          }}
        >
          <Interactive.Div
            name="Swift source"
            style={{
              width: 237,
              flexShrink: 0,
              backgroundColor: "#fff5df",
              padding: "24px 0 31px",
              fontSize: 108,
              textAlign: "center",
              border: "6px solid #19142a",
            }}
          >
            Swift
          </Interactive.Div>
          <div
            style={{
              fontSize: 84,
              opacity: interpolate(frame, [3, 8], [0, 1], clamp),
            }}
          >
            →
          </div>
          <Interactive.Div
            name="Swift intermediate language"
            style={{
              width: 163,
              flexShrink: 0,
              backgroundColor: "#fff5df",
              padding: "24px 0 31px",
              fontSize: 108,
              textAlign: "center",
              border: "6px solid #19142a",
              translate: interpolate(frame, [4, 15], ["0px 44px", "0px 0px"], {
                ...clamp,
                easing: easeOut,
              }),
              opacity: interpolate(frame, [4, 9], [0, 1], clamp),
            }}
          >
            SIL
          </Interactive.Div>
          <div
            style={{
              fontSize: 84,
              opacity: interpolate(frame, [11, 16], [0, 1], clamp),
            }}
          >
            →
          </div>
          <Interactive.Div
            name="Translated TLA+ model"
            style={{
              flex: 1,
              backgroundColor: "#dfff45",
              padding: "24px 0 31px",
              fontSize: 108,
              textAlign: "center",
              border: "6px solid #19142a",
              translate: interpolate(frame, [12, 25], ["0px 70px", "0px 0px"], {
                ...clamp,
                easing: easeOut,
              }),
              opacity: interpolate(frame, [12, 17], [0, 1], clamp),
            }}
          >
            TLA+
          </Interactive.Div>
        </div>
        <Interactive.Div
          name="Check the model in Swift"
          style={{
            position: "absolute",
            left: 50,
            top: 261,
            width: 812,
            backgroundColor: "#19142a",
            color: "#fff5df",
            fontSize: 91,
            textAlign: "center",
            padding: "30px 0 37px",
            whiteSpace: "nowrap",
            translate: interpolate(frame, [21, 40], ["0px 100px", "0px 0px"], {
              ...clamp,
              easing: easeOut,
            }),
            opacity: interpolate(frame, [21, 29], [0, 1], clamp),
          }}
        >
          Checks model in Swift
        </Interactive.Div>
      </div>
      <Interactive.Div
        name="JVM requirement"
        style={{
          position: "absolute",
          left: 0,
          top: 915,
          width: 1080,
          textAlign: "center",
          fontSize: 191,
          letterSpacing: -2,
          opacity: interpolate(frame, [37, 42], [0, 1], clamp),
          scale: interpolate(frame, [37, 45, 54], [0.88, 1.04, 1], clamp),
        }}
      >
        No JVM.
      </Interactive.Div>
    </Stage>
  );
}

function Release() {
  const frame = useCurrentFrame();
  return (
    <Stage background={ink} color={paper}>
      <div
        style={{
          position: "absolute",
          top: 177,
          width: 1080,
          textAlign: "center",
        }}
      >
        <Img
          src={staticFile("tla-mark.svg")}
          style={{
            width: 205,
            height: 205,
            translate: interpolate(frame, [0, 12], ["0px -22px", "0px 0px"], {
              ...clamp,
              easing: easeOut,
            }),
          }}
        />
      </div>
      <Interactive.Div
        name="Release title"
        style={{
          position: "absolute",
          top: 396,
          width: 1080,
          textAlign: "center",
          fontSize: 228,
          letterSpacing: -4,
        }}
      >
        TLA Swift
      </Interactive.Div>
      <Interactive.Div
        name="Version"
        style={{
          position: "absolute",
          top: 633,
          left: 355,
          width: 370,
          textAlign: "center",
          boxSizing: "border-box",
          fontSize: 112,
          padding: "8px 0 16px",
          backgroundColor: "#dfff45",
          color: "#19142a",
          rotate: "-3deg",
          scale: interpolate(frame, [0, 7, 14], [0.87, 1.045, 1], clamp),
        }}
      >
        v0.1.0
      </Interactive.Div>
      <div
        style={{ ...box(85, 850, 910), borderTop: "4px dashed #fff5df66" }}
      />
      <Interactive.Div
        name="GitHub repository"
        style={{
          position: "absolute",
          top: 902,
          width: 1080,
          textAlign: "center",
          color: "#dfff45",
          fontSize: 75,
          fontWeight: 700,
          whiteSpace: "nowrap",
        }}
      >
        github.com/ralphbibera/tla-swift
      </Interactive.Div>
      <Interactive.Div
        name="Upstream credit"
        style={{
          position: "absolute",
          top: 1027,
          width: 1080,
          textAlign: "center",
          fontSize: 69,
          fontWeight: 700,
        }}
      >
        A Swift port of @aidenybai’s tla-ts
      </Interactive.Div>
    </Stage>
  );
}

export function LaunchVideo() {
  return (
    <TransitionSeries name="Launch scenes">
      <TransitionSeries.Sequence
        name="Double-charge hook"
        durationInFrames={scenes.hook}
      >
        <Hook />
      </TransitionSeries.Sequence>
      <TransitionSeries.Sequence
        name="Checkout invariant"
        durationInFrames={scenes.rule}
      >
        <Rule />
      </TransitionSeries.Sequence>
      <TransitionSeries.Sequence
        name="Bounded search"
        durationInFrames={scenes.search}
      >
        <Search />
      </TransitionSeries.Sequence>
      <TransitionSeries.Sequence
        name="Counterexample trace"
        durationInFrames={scenes.trace}
      >
        <Trace />
      </TransitionSeries.Sequence>
      <TransitionSeries.Sequence
        name="Caught before your users"
        durationInFrames={scenes.caught}
      >
        <Caught />
      </TransitionSeries.Sequence>
      <TransitionSeries.Sequence
        name="How it works"
        durationInFrames={scenes.pipeline}
      >
        <Pipeline />
      </TransitionSeries.Sequence>
      <TransitionSeries.Sequence
        name="Release card"
        durationInFrames={scenes.release}
      >
        <Release />
      </TransitionSeries.Sequence>
    </TransitionSeries>
  );
}
