// Inline glyphs on a 16 unit grid, stroked with currentColor so high contrast and tints just work.
import type { CSSProperties } from "react";
import { ICON_STROKE } from "./constants";

interface IconProps {
  size: number;
  style?: CSSProperties;
}

const base = { viewBox: "0 0 16 16", fill: "none", stroke: "currentColor", strokeLinecap: "round", strokeLinejoin: "round", "aria-hidden": true } as const;

const Svg = ({ size, style, children }: IconProps & { children: React.ReactNode }) => (
  <svg {...base} width={size} height={size} strokeWidth={ICON_STROKE} style={{ display: "block", flex: "none", ...style }}>
    {children}
  </svg>
);

export const SearchIcon = (p: IconProps) => (
  <Svg {...p}>
    <circle cx="7" cy="7" r="4.5" />
    <path d="M10.5 10.5L14 14" />
  </Svg>
);

export const SparkleIcon = (p: IconProps) => (
  <Svg {...p}>
    <path d="M8 1.5C8.4 5 9.5 7.6 14.5 8C9.5 8.4 8.4 11 8 14.5C7.6 11 6.5 8.4 1.5 8C6.5 7.6 7.6 5 8 1.5Z" fill="currentColor" stroke="none" />
  </Svg>
);

export const StopIcon = (p: IconProps) => (
  <Svg {...p}>
    <rect x="3.5" y="3.5" width="9" height="9" rx="2" fill="currentColor" stroke="none" />
  </Svg>
);

export const CopyIcon = (p: IconProps) => (
  <Svg {...p}>
    <rect x="5.5" y="5.5" width="8" height="8" rx="1.8" />
    <path d="M10.5 3.5V3.3C10.5 2.3 9.7 1.5 8.7 1.5H3.8C2.8 1.5 2 2.3 2 3.3V8.2C2 9.2 2.8 10 3.8 10H4" />
  </Svg>
);

export const CheckIcon = (p: IconProps) => (
  <Svg {...p}>
    <path d="M3 8.5L6.5 12L13 4.5" />
  </Svg>
);

export const WarningIcon = (p: IconProps) => (
  <Svg {...p}>
    <path d="M8 2L14.5 13.5H1.5L8 2Z" />
    <path d="M8 6.5V9.5" />
    <circle cx="8" cy="11.6" r="0.4" fill="currentColor" />
  </Svg>
);

export const GearIcon = (p: IconProps) => (
  <Svg {...p}>
    <circle cx="8" cy="8" r="2.2" />
    <path d="M8 1.5V3M8 13V14.5M1.5 8H3M13 8H14.5M3.4 3.4L4.5 4.5M11.5 11.5L12.6 12.6M3.4 12.6L4.5 11.5M11.5 4.5L12.6 3.4" />
  </Svg>
);
