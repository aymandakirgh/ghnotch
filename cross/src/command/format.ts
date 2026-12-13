// CommandParser.format: whole numbers drop the decimal, the rest is trimmed to six digits.
// NumberFormatter rounds half-even on the decimal text of the double, which is what
// Intl does with roundingMode "halfEven"; the lib typings do not know that option yet.
const numberFormat = new Intl.NumberFormat("en-US", {
  maximumFractionDigits: 6,
  useGrouping: false,
  roundingMode: "halfEven",
} as Intl.NumberFormatOptions);

export function formatNumber(value: number): string {
  if (Math.round(value) === value && Math.abs(value) < 1e15) return String(value);
  const quirk = appleSixteenDigits(value);
  return quirk ?? numberFormat.format(value);
}

// Apple's NumberFormatter keeps only 16 significant digits for doubles in [2^53, 2^55), where
// every double is an even integer: 12345678901234567 prints as 12345678901234570, Intl gives
// ...568. Found by comparing 3710 random doubles from 2^-10 to 2^80 against Intl: these two
// binades were the only ones that differed. The fixtures pin the case, so the port follows it.
function appleSixteenDigits(value: number): string | null {
  const magnitude = Math.abs(value);
  if (magnitude < 2 ** 53 || magnitude >= 2 ** 55) return null;
  const digits = BigInt(magnitude).toString();
  if (digits.length <= 16) return null;
  // The last digit is even, so the cut digit is never a tie.
  let head = BigInt(digits.slice(0, 16));
  if (digits.charCodeAt(16) >= 53) head += 1n;
  return (value < 0 ? "-" : "") + head.toString() + "0".repeat(digits.length - 16);
}
