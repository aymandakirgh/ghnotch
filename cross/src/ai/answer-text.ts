// Port of AIAnswerText: the answer with its inline markdown interpreted, as plain text. Only
// bold, italic, code and links, line breaks kept. A half-streamed marker such as an unclosed
// `**` stays literal until its partner arrives, which is why offsets are measured on this text.
import { characters, trimWhitespace } from "../command/swift-text";

const PATTERNS: { re: RegExp; to: string }[] = [
  { re: /`([^`\n]+)`/g, to: "$1" },
  { re: /\[([^\]\n]+)\]\([^)\s]*\)/g, to: "$1" },
  { re: /(\*\*|__)(?=\S)([^\n]*?\S)\1/g, to: "$2" },
  { re: /(?<![*\w])\*(?=\S)([^*\n]*?\S)\*(?!\*)/g, to: "$1" },
  { re: /(?<![_\w])_(?=\S)([^_\n]*?\S)_(?![_\w])/g, to: "$1" },
];

export function renderInline(markdown: string): string {
  let out = markdown;
  for (const { re, to } of PATTERNS) out = out.replace(re, to);
  return out;
}

/** Length of the rendered answer in the unit the chunk runs use. */
export function renderedLength(markdown: string): number {
  return characters(renderInline(markdown)).length;
}

/** First non-empty line of the answer without its markers, capped at `limit` characters. */
export function firstLine(markdown: string, limit = 140): string {
  const line =
    renderInline(markdown)
      .split(/\r\n|[\n\r\u000B\u000C\u0085\u2028\u2029]/)
      .map(trimWhitespace)
      .find((candidate) => candidate !== "") ?? "";
  const chars = characters(line);
  return chars.length > limit ? chars.slice(0, limit).join("") : line;
}
