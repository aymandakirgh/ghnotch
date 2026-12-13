import { useEffect, useLayoutEffect, useRef, useState, type CSSProperties } from "react";
import {
  fadesLeadingEdge,
  marqueeFade,
  marqueeGap,
  overflows,
  scrollOffset,
} from "../nowplaying/marquee";
import { MS_PER_SECOND } from "../nowplaying/constants";

export interface NowPlayingMarqueeProps {
  text: string;
  /** Font, size, weight and colour come from the caller's type role. */
  style: CSSProperties;
  /** Reduced motion: the line stays put and ends in an ellipsis when it does not fit. */
  reduceMotion?: boolean;
}

/**
 * One line that scrolls only when it overflows. The box takes the width its parent gives it
 * (`minWidth: 0`, never the text's width), which is the Mac card's defect: without the minimum the
 * flex item grew to the title and the whole panel widened with it.
 */
export function NowPlayingMarquee({ text, style, reduceMotion = false }: NowPlayingMarqueeProps) {
  const box = useRef<HTMLDivElement>(null);
  const line = useRef<HTMLSpanElement>(null);
  const track = useRef<HTMLDivElement>(null);
  const [widths, setWidths] = useState({ text: 0, box: 0 });
  const scrolls = overflows(widths.text, widths.box);

  useLayoutEffect(() => {
    const measure = () => {
      const next = { text: line.current?.scrollWidth ?? 0, box: box.current?.clientWidth ?? 0 };
      setWidths((prev) => (prev.text === next.text && prev.box === next.box ? prev : next));
    };
    measure();
    const observer = new ResizeObserver(measure);
    if (box.current) observer.observe(box.current);
    if (line.current) observer.observe(line.current);
    return () => observer.disconnect();
  }, [text]);

  useEffect(() => {
    const node = track.current;
    if (!node || !scrolls || reduceMotion) return;
    const started = performance.now();
    let faded = false;
    let raf = 0;
    const frame = (now: number) => {
      const offset = scrollOffset(widths.text, widths.box, (now - started) / MS_PER_SECOND);
      node.style.transform = `translateX(${offset}px)`;
      const fade = fadesLeadingEdge(offset);
      if (fade !== faded) {
        faded = fade;
        box.current?.style.setProperty("--np-fade-start", fade ? "transparent" : "black");
      }
      raf = requestAnimationFrame(frame);
    };
    raf = requestAnimationFrame(frame);
    return () => {
      cancelAnimationFrame(raf);
      node.style.transform = "";
    };
  }, [scrolls, reduceMotion, widths.text, widths.box, text]);

  const running = scrolls && !reduceMotion;
  const mask = running
    ? `linear-gradient(to right, var(--np-fade-start, black), black ${marqueeFade}px, black calc(100% - ${marqueeFade}px), transparent)`
    : undefined;

  return (
    <div
      ref={box}
      style={{
        minWidth: 0,
        width: "100%",
        overflow: "hidden",
        whiteSpace: "nowrap",
        maskImage: mask,
        WebkitMaskImage: mask,
        ...style,
      }}
    >
      <div ref={track} style={{ display: running ? "flex" : "block", width: running ? "max-content" : undefined, gap: marqueeGap }}>
        <span
          ref={line}
          style={{
            display: running ? "block" : "inline-block",
            flex: "none",
            maxWidth: running ? undefined : "100%",
            overflow: running ? undefined : "hidden",
            textOverflow: running ? undefined : "ellipsis",
            verticalAlign: "top",
          }}
        >
          {text}
        </span>
        {running ? (
          <span aria-hidden="true" style={{ flex: "none" }}>
            {text}
          </span>
        ) : null}
      </div>
    </div>
  );
}
