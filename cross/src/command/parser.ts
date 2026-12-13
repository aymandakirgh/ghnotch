// Port of CommandParser.swift: every entry is parsed on the device first, nothing leaves it.
import { evaluate } from "./arithmetic";
import { formatNumber } from "./format";
import {
  characters,
  isAsciiCharacter,
  isNumberCharacter,
  isWhitespaceCharacter,
  lowercased,
  trimWhitespace,
  trimWhitespaceAndNewlines,
  uppercased,
} from "./swift-text";

export interface CommandResult {
  output: string;
  /** True when a local handler resolved it; false means it belongs to the AI endpoint. */
  handledLocally: boolean;
}

export const HELP_TEXT =
  "Commands: math (2+2), 20% of 80, count <text>, wc <text>, upper/lower <text>, " +
  "reverse <text>, base64/unbase64 <text>, date, time, help";

export const NO_LOCAL_HANDLER =
  "No local handler. Add an AI endpoint in Settings to send this to your model.";

export interface CommandParserOptions {
  /** Injectable clock so `date` / `time` / `now` are testable. */
  now?: () => Date;
  /** BCP 47 locale for the date line; undefined follows the system, like DateFormatter. */
  locale?: string;
  timeZone?: string;
}

const local = (output: string): CommandResult => ({ output, handledLocally: true });

export class CommandParser {
  private readonly now: () => Date;
  private readonly dateFormat: Intl.DateTimeFormat;

  constructor(options: CommandParserOptions = {}) {
    this.now = options.now ?? (() => new Date());
    this.dateFormat = new Intl.DateTimeFormat(options.locale, {
      dateStyle: "medium",
      timeStyle: "short",
      timeZone: options.timeZone,
    });
  }

  /** Returns null for empty input (nothing to show). */
  parse(raw: string): CommandResult | null {
    const input = trimWhitespaceAndNewlines(raw);
    if (input === "") return null;
    const lowered = lowercased(input);

    if (lowered === "help") return local(HELP_TEXT);
    if (lowered === "date" || lowered === "time" || lowered === "now") {
      return local(this.dateFormat.format(this.now()));
    }
    const counted = remainder("count ", input) ?? remainder("wc ", input);
    if (counted !== null) {
      const chars = characters(counted);
      let words = 0;
      let inWord = false;
      for (const char of chars) {
        const space = isWhitespaceCharacter(char);
        if (!space && !inWord) words += 1;
        inWord = !space;
      }
      return local(`${words} words · ${chars.length} characters`);
    }
    const upper = remainder("upper ", input);
    if (upper !== null) return local(uppercased(upper));
    const lower = remainder("lower ", input);
    if (lower !== null) return local(lowercased(lower));
    const reversed = remainder("reverse ", input);
    if (reversed !== null) return local(characters(reversed).reverse().join(""));
    const encode = remainder("base64 ", input);
    if (encode !== null) return local(base64Encode(encode));
    const decode = remainder("unbase64 ", input);
    if (decode !== null) return local(base64Decode(decode));

    const percent = percentage(input);
    if (percent !== null) return local(formatNumber(percent));
    const value = evaluate(input);
    if (value !== null) return local(formatNumber(value));

    return { output: NO_LOCAL_HANDLER, handledLocally: false };
  }
}

/** Case-insensitive prefix match by grapheme cluster; returns the trimmed rest, or null. */
function remainder(prefix: string, input: string): string | null {
  const head = characters(lowercased(prefix));
  const lowered = characters(lowercased(input));
  for (let i = 0; i < head.length; i += 1) if (lowered[i] !== head[i]) return null;
  const body = characters(input).slice(characters(prefix).length).join("");
  const trimmed = trimWhitespace(body);
  return trimmed === "" ? null : trimmed;
}

/** `"<n>% of <m>"`; null otherwise, so plain "... of ..." phrases still reach the AI. */
export function percentage(input: string): number | null {
  const lowered = lowercased(input);
  const at = lowered.indexOf("% of ");
  if (at < 0) return null;
  const percent = plainDecimal(trimWhitespace(lowered.slice(0, at)));
  const base = plainDecimal(trimWhitespace(lowered.slice(at + "% of ".length)));
  if (percent === null || base === null) return null;
  const value = (percent / 100) * base;
  return Number.isFinite(value) ? value : null;
}

/**
 * Optional leading minus, ASCII digits and at most one point. Number() would also take
 * "1e3", "0x10" and "inf", which must fall through to the AI endpoint.
 */
function plainDecimal(text: string): number | null {
  if (text === "") return null;
  let sawDigit = false;
  let sawDot = false;
  const chars = characters(text);
  for (let offset = 0; offset < chars.length; offset += 1) {
    const char = chars[offset] as string;
    if (char === "-") {
      if (offset !== 0) return null;
    } else if (char === ".") {
      if (sawDot) return null;
      sawDot = true;
    } else if (isAsciiCharacter(char) && isNumberCharacter(char)) {
      sawDigit = true;
    } else {
      return null;
    }
  }
  return sawDigit ? Number(text) : null;
}

function base64Encode(text: string): string {
  let binary = "";
  for (const byte of new TextEncoder().encode(text)) binary += String.fromCharCode(byte);
  return btoa(binary);
}

// Foundation's Data(base64Encoded:) wants canonical padding and no whitespace; atob is
// more forgiving, so check the shape first.
const STRICT_BASE64 = /^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/;

function base64Decode(text: string): string {
  if (!STRICT_BASE64.test(text)) return "Invalid base64";
  const binary = atob(text);
  const bytes = Uint8Array.from(binary, (char) => char.charCodeAt(0));
  try {
    // ignoreBOM keeps a leading U+FEFF, as String(data:encoding:) does.
    return new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes);
  } catch {
    return "Decoded bytes are not valid UTF-8";
  }
}
