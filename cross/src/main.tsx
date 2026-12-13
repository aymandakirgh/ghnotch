import { StrictMode } from "react";
import { createRoot } from "react-dom/client";
import { getEnv, isTauri, tauriIpc, type EnvInfo, type HoldState, type Ipc } from "./ipc";
import { reduceEvent } from "./nowplaying";
import type { MediaSource } from "./nowplaying/source";
import { Island } from "./ui/Island";
import { AI_ANSWER_PEEK_SECONDS } from "./state/constants";
import { COLLAPSED, EXPANDED, nowPlayingPeek, peek, type NotchState } from "./state";

const root = createRoot(document.getElementById("root")!);

/** The state `--hold` or `?hold=` starts in; a music peek needs the track's identity. */
async function holdState(hold: HoldState | null | undefined, media: MediaSource): Promise<NotchState> {
  switch (hold) {
    case "expanded":
      return EXPANDED;
    case "peek-music": {
      const track = reduceEvent(await media.snapshot());
      return track ? peek(nowPlayingPeek(track.identity).id, nowPlayingPeek(track.identity).duration) : COLLAPSED;
    }
    case "peek-ai":
      return peek("ai:1", AI_ANSWER_PEEK_SECONDS);
    default:
      return COLLAPSED;
  }
}

async function start(): Promise<void> {
  if (isTauri()) {
    const env = await getEnv();
    let ipc: Ipc = tauriIpc;
    let now: (() => Date) | undefined;
    let seedPrompt: string | undefined;
    if (env.fakeData && env.fake) {
      // --fake-data: no player and no model are touched; the clock stands still.
      const { createMockAi, createMockMedia } = await import("./ipc.mock");
      const instant = env.hold === "peek-ai";
      ipc = {
        ...tauriIpc,
        ai: createMockAi({ answer: env.fake.aiAnswer, ...(instant ? { chunkMs: 0, thinkMs: 0 } : {}) }),
        media: createMockMedia(env.hold === "peek-music" || env.fake.track.isPlaying ? toTrack(env) : null),
      };
      now = () => new Date(env.fake?.nowEpochMs ?? 0);
      if (instant) seedPrompt = env.fake.aiPrompt;
    }
    const initialState = await holdState(env.hold, ipc.media);
    root.render(
      <StrictMode>
        <Island
          ipc={ipc}
          locale={env.locale ?? navigator.language}
          {...(now ? { now } : {})}
          {...(seedPrompt ? { seedPrompt } : {})}
          {...(initialState.kind !== "collapsed" ? { initialState } : {})}
        />
      </StrictMode>,
    );
    return;
  }
  // `pnpm dev` in a browser: scenarios from the query string, no Tauri.
  const { createMockAi, createMockIpc, scenarioFromQuery } = await import("./ipc.mock");
  const scenario = scenarioFromQuery(location.search, navigator.language);
  const instant = scenario.hold === "peek-ai";
  const ipc: Ipc = createMockIpc(scenario, undefined, {
    track: scenario.track,
    endpointSet: scenario.endpointSet,
    answer: scenario.answer,
    aiError: scenario.aiError,
    ...(instant ? { ai: createMockAi({ answer: scenario.answer, chunkMs: 0, thinkMs: 0 }) } : {}),
  });
  const initialState = await holdState(scenario.hold, ipc.media);
  root.render(
    <StrictMode>
      <Island
        ipc={ipc}
        locale={scenario.locale}
        hourCycle={scenario.hourCycle}
        initialState={initialState}
        {...(instant ? { seedPrompt: "What is the capital of Italy?" } : {})}
        {...(scenario.now ? { now: scenario.now } : {})}
      />
    </StrictMode>,
  );
}

const toTrack = (env: EnvInfo) => (env.fake ? env.fake.track : null);

void start();
