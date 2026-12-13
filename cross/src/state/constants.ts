// The only file under src/state and src/layout allowed to hold numeric literals (see
// tokens-only.test.ts). Each value below has no home in tokens.json yet: gen-tokens.ts reads
// NowPlayingActivityLogic but not AIActivityLogic, and the expanded height default lives in the
// Mac view model. Move them into the generator, then delete them here.

/** AIActivityLogic.peekDuration (Swift), seconds. */
export const AI_ANSWER_PEEK_SECONDS = 4;

/** NotchViewModel.expandedContentHeight default (Swift), points: avoids a zero-height first expansion. */
export const DEFAULT_EXPANDED_CONTENT_HEIGHT = 360;

/** Unit conversion for the real clock. */
export const MS_PER_SECOND = 1000;
