// Swift String semantics the Mac code relies on, reproduced so the TypeScript port gives the
// same answers on the shared fixtures (architecture section 3.1). JS differs from Swift in
// four places: Character is a grapheme cluster, trimming sets, lowercasing is context free,
// and `isNumber` / `isWhitespace` look at the first scalar only.

const segmenter = new Intl.Segmenter(undefined, { granularity: "grapheme" });

/** Swift `Array(string)`: the string as grapheme clusters. */
export function characters(text: string): string[] {
  return Array.from(segmenter.segment(text), (part) => part.segment);
}

// CharacterSet.whitespacesAndNewlines: Unicode Z*, tab, U+000A to U+000D, U+0085.
// JS trim() would also strip U+FEFF and leave U+0085, so it cannot be used.
const WHITESPACE_AND_NEWLINES = "[\\p{Z}\\t\\n\\u000B\\u000C\\r\\u0085]";
const trimBoth = new RegExp(`^${WHITESPACE_AND_NEWLINES}+|${WHITESPACE_AND_NEWLINES}+$`, "gu");
// CharacterSet.whitespaces: Zs and tab (no line breaks).
const trimSpaces = /^[\p{Zs}\t]+|[\p{Zs}\t]+$/gu;

export function trimWhitespaceAndNewlines(text: string): string {
  return text.replace(trimBoth, "");
}

export function trimWhitespace(text: string): string {
  return text.replace(trimSpaces, "");
}

/** Swift `Character.isNumber`: the first scalar has a numeric type (Unicode N*). */
export function isNumberCharacter(character: string): boolean {
  return /^\p{N}/u.test(character);
}

/** Swift `Character.isWhitespace`: the first scalar has the White_Space property. */
export function isWhitespaceCharacter(character: string): boolean {
  return /^\p{White_Space}/u.test(character);
}

/** Swift `Character.isASCII` for one grapheme cluster. */
export function isAsciiCharacter(character: string): boolean {
  if (character === "\r\n") return true;
  return character.length === 1 && character.charCodeAt(0) < 0x80;
}

/**
 * Swift `lowercased()` maps each scalar alone. JS `toLowerCase()` applies Final_Sigma
 * ("ΑΣ" becomes "ας"), so lowercase one code point at a time.
 */
export function lowercased(text: string): string {
  let out = "";
  for (const scalar of text) out += scalar.toLowerCase();
  return out;
}

export function uppercased(text: string): string {
  return text.toUpperCase();
}
