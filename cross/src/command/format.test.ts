import { describe, expect, it } from "vitest";
import { formatNumber } from "./format";

// Values read from Apple's NumberFormatter (maximumFractionDigits 6, en_US_POSIX, no grouping).
describe("formatNumber", () => {
  it.each([
    [4, "4"],
    [-0, "0"],
    [0.1 + 0.2, "0.3"],
    [1 / 3, "0.333333"],
    [-4e-7, "-0"],
    [0.0000015, "0.000002"],
    [0.0000025, "0.000002"],
    [1e15, "1000000000000000"],
    [1e20, "100000000000000000000"],
    [9.876543210987654e16, "98765432109876540"],
    [123456789.123456789, "123456789.123457"],
  ])("%j -> %s", (value, expected) => {
    expect(formatNumber(value)).toBe(expected);
  });

  it("keeps 16 significant digits in [2^53, 2^55) like Apple, not elsewhere", () => {
    expect(formatNumber(12345678901234568)).toBe("12345678901234570");
    expect(formatNumber(18014398509481984)).toBe("18014398509481980");
    expect(formatNumber(13258873632795948)).toBe("13258873632795950");
    expect(formatNumber(29357724437962556)).toBe("29357724437962560");
    expect(formatNumber(-12345678901234568)).toBe("-12345678901234570");
    expect(formatNumber(9007199254740992)).toBe("9007199254740992");
    expect(formatNumber(123456789012345660)).toBe("123456789012345660");
  });
});
