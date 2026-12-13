// Port of ArithmeticEvaluator.swift. Recursive descent over
//   expression = term (('+' | '-') term)*
//   term       = factor (('*' | '/') factor)*
//   factor     = '-' factor | '(' expression ')' | number
// Returns null on malformed input or a non-finite result, never throws.
import { characters, isNumberCharacter } from "./swift-text";

// Swift reads the digit run with Character.isNumber (any Unicode number, so "½" and
// Arabic-Indic digits join the run) and then Double() rejects everything but ASCII.
const ASCII_DECIMAL = /^(?:\d+\.?\d*|\.\d+)$/;

class Parser {
  private readonly chars: string[];
  private position = 0;

  constructor(input: string) {
    this.chars = characters(input);
  }

  parseExpression(): number | null {
    let result = this.parseTerm();
    if (result === null) return null;
    for (let op = this.peekOperator("+-"); op !== null; op = this.peekOperator("+-")) {
      this.position += 1;
      const rhs = this.parseTerm();
      if (rhs === null) return null;
      result = op === "+" ? result + rhs : result - rhs;
    }
    return result;
  }

  private parseTerm(): number | null {
    let result = this.parseFactor();
    if (result === null) return null;
    for (let op = this.peekOperator("*/"); op !== null; op = this.peekOperator("*/")) {
      this.position += 1;
      const rhs = this.parseFactor();
      if (rhs === null) return null;
      result = op === "*" ? result * rhs : result / rhs;
    }
    return result;
  }

  private parseFactor(): number | null {
    this.skipSpaces();
    const char = this.current;
    if (char === undefined) return null;
    if (char === "-") {
      this.position += 1;
      const value = this.parseFactor();
      return value === null ? null : -value;
    }
    if (char === "(") {
      this.position += 1;
      const value = this.parseExpression();
      if (value === null) return null;
      this.skipSpaces();
      if (this.current !== ")") return null;
      this.position += 1;
      return value;
    }
    return this.parseNumber();
  }

  private parseNumber(): number | null {
    this.skipSpaces();
    let digits = "";
    let seenDot = false;
    for (let char = this.current; char !== undefined; char = this.current) {
      if (isNumberCharacter(char)) {
        digits += char;
      } else if (char === "." && !seenDot) {
        seenDot = true;
        digits += char;
      } else {
        break;
      }
      this.position += 1;
    }
    return ASCII_DECIMAL.test(digits) ? Number(digits) : null;
  }

  get isAtEnd(): boolean {
    this.skipSpaces();
    return this.position >= this.chars.length;
  }

  private get current(): string | undefined {
    return this.chars[this.position];
  }

  private skipSpaces(): void {
    while (this.current === " " || this.current === "\t") this.position += 1;
  }

  private peekOperator(operators: string): string | null {
    this.skipSpaces();
    const char = this.current;
    return char !== undefined && char.length === 1 && operators.includes(char) ? char : null;
  }
}

export function evaluate(input: string): number | null {
  const parser = new Parser(input);
  const value = parser.parseExpression();
  if (value === null || !parser.isAtEnd) return null;
  return Number.isFinite(value) ? value : null;
}
