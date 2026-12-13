// Port of CommandBarKeyLogic.swift: Esc stops a running answer first, a second Esc closes.
export type CommandBarKey = "up" | "down" | "escape";
export type CommandBarKeyAction = "historyPrevious" | "historyNext" | "cancelStream" | "collapse";

export function keyAction(key: CommandBarKey, isBusy: boolean): CommandBarKeyAction {
  switch (key) {
    case "up":
      return "historyPrevious";
    case "down":
      return "historyNext";
    case "escape":
      return isBusy ? "cancelStream" : "collapse";
  }
}
