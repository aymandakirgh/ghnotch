// Inline markdown for the answer: bold, italic, code and links, with the same offsets as
// renderInline (src/ai), because the chunk fade measures its runs on that text. The patterns are
// the same ones; each wraps its content in private-use markers instead of dropping the syntax.
import { renderInline } from "../ai/answer-text";
import { characters } from "../command/swift-text";

export const BOLD = 1;
export const ITALIC = 2;
export const CODE = 4;
export const LINK = 8;

export interface StyledChar {
  ch: string;
  flags: number;
}

const OPEN = ["", "", "", ""] as const;
const CLOSE = ["", "", "", ""] as const;
const FLAG_OF = [CODE, LINK, BOLD, ITALIC] as const;

const PATTERNS: { re: RegExp; group: string; kind: number }[] = [
  { re: /`([^`\n]+)`/g, group: "$1", kind: 0 },
  { re: /\[([^\]\n]+)\]\([^)\s]*\)/g, group: "$1", kind: 1 },
  { re: /(\*\*|__)(?=\S)([^\n]*?\S)\1/g, group: "$2", kind: 2 },
  { re: /(?<![*\w])\*(?=\S)([^*\n]*?\S)\*(?!\*)/g, group: "$1", kind: 3 },
  { re: /(?<![_\w])_(?=\S)([^_\n]*?\S)_(?![_\w])/g, group: "$1", kind: 3 },
];

/** One entry per grapheme of `renderInline(markdown)`, with the styles that cover it. */
export function styledChars(markdown: string): StyledChar[] {
  const plain = renderInline(markdown);
  let marked = markdown;
  for (const { re, group, kind } of PATTERNS) marked = marked.replace(re, `${OPEN[kind]}${group}${CLOSE[kind]}`);
  const out: StyledChar[] = [];
  let flags = 0;
  for (const ch of characters(marked)) {
    const open = (OPEN as readonly string[]).indexOf(ch);
    const close = (CLOSE as readonly string[]).indexOf(ch);
    if (open >= 0) flags |= FLAG_OF[open] as number;
    else if (close >= 0) flags &= ~(FLAG_OF[close] as number);
    else out.push({ ch, flags });
  }
  // A pattern that saw markers from an earlier one can shift the text; then the offsets win.
  if (out.map((c) => c.ch).join("") !== plain) return characters(plain).map((ch) => ({ ch, flags: 0 }));
  return out;
}

/** Character ranges of the paragraphs: a blank line (two or more newlines) ends one. */
export function paragraphRanges(chars: readonly StyledChar[]): [number, number][] {
  const ranges: [number, number][] = [];
  let start = 0;
  let i = 0;
  while (i < chars.length) {
    if (chars[i]?.ch !== "\n") {
      i += 1;
      continue;
    }
    let end = i;
    while (end < chars.length && chars[end]?.ch === "\n") end += 1;
    if (end - i >= 2) {
      if (i > start) ranges.push([start, i]);
      start = end;
    }
    i = end;
  }
  if (start < chars.length) ranges.push([start, chars.length]);
  return ranges;
}
