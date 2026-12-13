// The island shell: one SVG path on the shared spring, the collapsed pill (time left, battery
// right) always in the notch band, and the panel that stages in below it. State comes from the
// ported controller; this file only turns pointer, keyboard and IPC events into its events and its
// states into motion. Pointer logic is document-wide and rect-based because the window is click-
// through outside the island and the native side decides who receives events (ARCHITECTURE 1.1).
import { useEffect, useMemo, useRef, useState, type CSSProperties } from "react";
import { useA11y, type A11yFlags } from "../a11y";
import type { BatterySnapshot } from "../battery/types";
import { useBattery } from "../battery/useBattery";
import { useClock } from "../clock/useClock";
import type { HourCycle } from "../clock/format";
import type { Ipc, Rect, Size } from "../ipc";
import { NotchLayout } from "../layout";
import { ContentStageMotion, hiddenStage, IslandMotion, shownStage, stageStyle } from "../motion";
import { COLLAPSED, DEFAULT_EXPANDED_CONTENT_HEIGHT, NotchController, type NotchState } from "../state";
import { palette, whiteAlpha } from "../tokens";
import { Collapsed } from "./Collapsed";
import { Expanded, type ExpandedSlots } from "./Expanded";
import { centerOffset, hairline } from "./spacing.provisional";

export interface IslandProps {
  ipc: Ipc;
  locale: string;
  hourCycle?: HourCycle | undefined;
  /** Injected so the mock and tests own the time. */
  now?: () => Date;
  /** `--hold`: start in this state with no animation. */
  initialState?: NotchState;
  initialBattery?: BatterySnapshot;
  initialA11y?: A11yFlags;
  /** Work area of the display; read from the shell when absent. */
  workArea?: Size;
  slots?: ExpandedSlots;
}

const systemNow = (): Date => new Date();
const GRADIENT_ID = "island-stroke";

const screenWorkArea = (): Size =>
  typeof screen === "undefined" ? { width: 0, height: 0 } : { width: screen.availWidth, height: screen.availHeight };

const union = (a: Rect, b: Rect): Rect => {
  const x = Math.min(a.x, b.x);
  const y = Math.min(a.y, b.y);
  return { x, y, width: Math.max(a.x + a.width, b.x + b.width) - x, height: Math.max(a.y + a.height, b.y + b.height) - y };
};

export function Island({ ipc, locale, hourCycle, now = systemNow, initialState, initialBattery, initialA11y, workArea, slots }: IslandProps) {
  const a11y = useA11y(ipc, initialA11y);
  const battery = useBattery(ipc, initialBattery);
  const date = useClock(now);

  const [state, setState] = useState<NotchState>(initialState ?? COLLAPSED);
  const [work, setWork] = useState<Size>(workArea ?? screenWorkArea());
  const [contentHeight, setContentHeight] = useState(DEFAULT_EXPANDED_CONTENT_HEIGHT);

  const layout = useMemo(() => new NotchLayout({ workArea: { x: 0, y: 0, ...work } }), [work]);
  const layoutRef = useRef(layout);
  layoutRef.current = layout;
  const a11yRef = useRef(a11y);
  a11yRef.current = a11y;

  const panelRef = useRef<HTMLDivElement>(null);
  const pathRef = useRef<SVGPathElement>(null);
  const clipRef = useRef<HTMLDivElement>(null);
  const stageRef = useRef<HTMLDivElement>(null);
  const hitRef = useRef<HTMLDivElement>(null);
  const measureRef = useRef<HTMLDivElement>(null);

  const panel = layout.panelFrame();
  const expanded = state.kind === "expanded";
  const sizeOptions = { contentHeight };

  const lastSent = useRef<string>("");
  const [controller] = useState(() => {
    const created = new NotchController({ onStateChange: setState });
    if (initialState) created.state = initialState;
    return created;
  });

  const [motion] = useState(() => {
    const placeHit = (rect: Rect): void => {
      const hit = hitRef.current;
      if (!hit) return;
      hit.style.left = `${rect.x}px`;
      hit.style.width = `${rect.width}px`;
      hit.style.height = `${rect.height}px`;
    };
    const created: IslandMotion = new IslandMotion(layout.islandGeometry(initialState ?? COLLAPSED, sizeOptions), {
      bounds: () => {
        const frame = layoutRef.current.panelFrame();
        return { width: frame.width, height: frame.height };
      },
      reduceMotion: () => a11yRef.current.reduceMotion,
      onPath: (path, geometry) => {
        pathRef.current?.setAttribute("d", path);
        if (clipRef.current) clipRef.current.style.clipPath = `path("${path}")`;
        const frame = layoutRef.current.panelFrame();
        const rect = { x: centerOffset(frame.width, geometry.width), y: 0, width: geometry.width, height: geometry.height };
        placeHit(rect);
        // Once the spring has come to rest the shell gets the exact final rect.
        if (!created.isMoving) report(rect);
      },
    });
    return created;
  });

  // The shell hears the union of start and end while moving and the end rect when settled; the
  // same value twice in a row is dropped.
  const report = (rect: Rect): void => {
    const key = `${rect.x}|${rect.y}|${rect.width}|${rect.height}|${controller.isExpanded}|${controller.pinned}`;
    if (key === lastSent.current) return;
    lastSent.current = key;
    void ipc.setIslandRect(rect, controller.isExpanded, controller.pinned).catch(() => undefined);
  };
  const reportRef = useRef(report);
  reportRef.current = report;

  const [stage] = useState(() => {
    const onStage = (value: typeof shownStage): void => {
      const element = stageRef.current;
      if (!element) return;
      const style = stageStyle(value);
      element.style.opacity = style.opacity;
      element.style.filter = style.filter;
      element.style.transform = style.transform;
    };
    return new ContentStageMotion((initialState ?? COLLAPSED).kind === "expanded" ? shownStage : hiddenStage, {
      reduceMotion: () => a11yRef.current.reduceMotion,
      onStage,
    });
  });

  useEffect(() => {
    void ipc.getWorkArea().then((value) => !workArea && setWork(value)).catch(() => undefined);
  }, [ipc, workArea]);

  // The expanded column's own height drives the island height, as the Mac view reports it.
  useEffect(() => {
    const element = measureRef.current;
    if (!element || typeof ResizeObserver === "undefined") return;
    const observer = new ResizeObserver(() => {
      controller.expandedContentHeight = element.offsetHeight;
      setContentHeight(element.offsetHeight);
    });
    observer.observe(element);
    return () => observer.disconnect();
  }, [controller]);

  const wasExpanded = useRef(initialState?.kind === "expanded");
  const mounted = useRef(false);
  useEffect(() => {
    const target = layout.islandGeometry(state, sizeOptions);
    const frame = layout.panelFrame();
    const targetRect = { x: centerOffset(frame.width, target.width), y: 0, width: target.width, height: target.height };
    if (!mounted.current) {
      mounted.current = true;
      motion.set(target);
      return;
    }
    const current = motion.geometry;
    const from = { x: centerOffset(frame.width, current.width), y: 0, width: current.width, height: current.height };
    reportRef.current(union(from, targetRect));
    motion.moveTo(target, expanded ? "open" : "close");
    if (expanded !== wasExpanded.current) {
      if (expanded) stage.show();
      else stage.hide();
    }
    wasExpanded.current = expanded;
    // `state` identity changes only on a real transition; the rest are layout inputs.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [state, contentHeight, layout]);

  // Focus is requested only by a click and given back on collapse.
  const hadFocus = useRef(false);
  useEffect(() => {
    if (!expanded && hadFocus.current) {
      hadFocus.current = false;
      void ipc.setFocusable(false).catch(() => undefined);
      if (document.activeElement instanceof HTMLElement) document.activeElement.blur();
    }
  }, [expanded, ipc]);

  useEffect(() => {
    let inside = false;
    const isInside = (x: number, y: number): boolean => {
      const box = panelRef.current?.getBoundingClientRect();
      if (!box) return false;
      const g = motion.geometry;
      const left = box.left + centerOffset(box.width, g.width);
      return x >= left && x <= left + g.width && y >= box.top && y <= box.top + g.height;
    };
    const take = (): void => {
      hadFocus.current = true;
      void ipc.setFocusable(true).then(() => requestAnimationFrame(() => measureRef.current?.focus({ preventScroll: true }))).catch(() => undefined);
    };
    const onMove = (event: PointerEvent): void => {
      const now = isInside(event.clientX, event.clientY);
      if (now === inside) return;
      inside = now;
      if (now) controller.pointerEntered();
      else controller.pointerLeft();
    };
    const onLeave = (): void => {
      if (!inside) return;
      inside = false;
      controller.pointerLeft();
    };
    const onDown = (event: PointerEvent): void => {
      if (isInside(event.clientX, event.clientY)) {
        controller.handle({ kind: "tap" });
        if (controller.isExpanded) take();
      } else {
        controller.handle({ kind: "clickAway" });
      }
    };
    const onKey = (event: KeyboardEvent): void => {
      if (event.key === "Escape") controller.pressEscape();
    };
    const onBlur = (): void => {
      if (!hadFocus.current) return;
      controller.handle({ kind: "clickAway" });
    };
    document.addEventListener("pointermove", onMove);
    document.documentElement.addEventListener("mouseleave", onLeave);
    document.addEventListener("pointerdown", onDown);
    document.addEventListener("keydown", onKey);
    window.addEventListener("blur", onBlur);
    let unlisten: (() => void) | undefined;
    let live = true;
    void ipc.onCollapse(() => controller.handle({ kind: "clickAway" })).then((off) => {
      if (live) unlisten = off;
      else off();
    });
    return () => {
      live = false;
      unlisten?.();
      document.removeEventListener("pointermove", onMove);
      document.documentElement.removeEventListener("mouseleave", onLeave);
      document.removeEventListener("pointerdown", onDown);
      document.removeEventListener("keydown", onKey);
      window.removeEventListener("blur", onBlur);
    };
  }, [controller, ipc, motion]);

  const { highContrast } = a11y;
  const path = motion.path;
  const geometry = motion.geometry;
  const hit: CSSProperties = {
    position: "absolute",
    top: 0,
    left: centerOffset(panel.width, geometry.width),
    width: geometry.width,
    height: geometry.height,
    pointerEvents: "none",
  };
  const fill = highContrast ? "Canvas" : "black";
  const stroke = highContrast ? "ButtonText" : `url(#${GRADIENT_ID})`;
  const stageNow = expanded ? shownStage : hiddenStage;

  return (
    <div data-island={state.kind} style={{ position: "fixed", inset: 0, overflow: "hidden", pointerEvents: "none" }}>
      <div ref={panelRef} style={{ position: "relative", margin: "0 auto", width: panel.width, height: panel.height }}>
        <svg aria-hidden="true" width={panel.width} height={panel.height} style={{ position: "absolute", inset: 0, overflow: "visible" }}>
          <defs>
            <linearGradient id={GRADIENT_ID} x1="0" y1="0" x2="0" y2="1">
              <stop offset="0" stopColor={whiteAlpha(0)} />
              <stop offset="1" stopColor={whiteAlpha(palette.level.border)} />
            </linearGradient>
          </defs>
          <path ref={pathRef} d={path} fill={fill} stroke={stroke} strokeWidth={hairline} vectorEffect="non-scaling-stroke" />
        </svg>
        <div ref={clipRef} style={{ position: "absolute", inset: 0, clipPath: `path("${path}")` }}>
          <Collapsed
            date={date}
            locale={locale}
            hourCycle={hourCycle}
            battery={battery}
            highContrast={highContrast}
            receded={expanded}
            reduceMotion={a11y.reduceMotion}
            width={layout.notchWidth()}
            height={layout.notchHeight}
          />
          <div ref={stageRef} style={{ position: "absolute", inset: 0, ...stageStyle(stageNow) }}>
            <Expanded
              date={date}
              locale={locale}
              hourCycle={hourCycle}
              battery={battery}
              highContrast={highContrast}
              width={layout.islandSize({ kind: "expanded" }, sizeOptions).width}
              top={layout.notchHeight}
              active={expanded}
              contentRef={measureRef}
              {...(slots ? { slots } : {})}
            />
          </div>
        </div>
        <div
          ref={hitRef}
          role="button"
          tabIndex={0}
          aria-expanded={expanded}
          aria-label={expanded ? "Close island" : "Open island"}
          onKeyDown={(event) => {
            if (event.key === "Enter" || event.key === " ") {
              event.preventDefault();
              controller.handle({ kind: expanded ? "escape" : "tap" });
            }
          }}
          style={hit}
        />
      </div>
    </div>
  );
}
