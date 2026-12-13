//! Meaning of one SSE event of an OpenAI-compatible `/chat/completions` stream, a port of
//! `ChatStreamDecoder.swift`. The Swift version decodes with `Codable`, so any wrongly typed
//! field makes the whole chunk unreadable; this port checks the same fields the same way.
//! Tested on `fixtures/chat-decoder.json`.

use serde_json::Value;

pub const UNREADABLE: &str = "Could not read the model's response.";
pub const SERVER_ERROR: &str = "The server reported an error.";

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ChatStreamItem {
    Delta(String),
    Done,
    Error(String),
}

/// Returns `None` for events that carry nothing to show (role-only first chunk, empty deltas,
/// usage-only chunks).
pub fn decode(data: &str) -> Option<ChatStreamItem> {
    // Same set as Foundation's `whitespacesAndNewlines`.
    let payload = data.trim_matches(char::is_whitespace);
    if payload == "[DONE]" {
        return Some(ChatStreamItem::Done);
    }
    match parse(payload) {
        Some(result) => result,
        None => Some(ChatStreamItem::Error(UNREADABLE.to_owned())),
    }
}

/// `None` = undecodable. `Some(None)` = readable but nothing to show.
fn parse(payload: &str) -> Option<Option<ChatStreamItem>> {
    let root: Value = serde_json::from_str(payload).ok()?;
    let root = root.as_object()?;
    // Both fields are decoded before either is used, as the Swift struct does.
    let error = match root.get("error") {
        None | Some(Value::Null) => None,
        Some(Value::String(text)) => Some(text.clone()),
        Some(Value::Object(object)) => Some(match object.get("message") {
            None | Some(Value::Null) => SERVER_ERROR.to_owned(),
            Some(Value::String(text)) => text.clone(),
            Some(_) => return None,
        }),
        Some(_) => return None,
    };
    let first = match root.get("choices") {
        None | Some(Value::Null) => None,
        Some(Value::Array(choices)) => {
            let mut first = None;
            for (i, choice) in choices.iter().enumerate() {
                let decoded = choice_of(choice)?;
                if i == 0 {
                    first = Some(decoded);
                }
            }
            first
        }
        Some(_) => return None,
    };
    if let Some(text) = error {
        return Some(Some(ChatStreamItem::Error(text)));
    }
    let Some((content, finish)) = first else { return Some(None) };
    if let Some(content) = content.filter(|c| !c.is_empty()) {
        return Some(Some(ChatStreamItem::Delta(content)));
    }
    if finish.is_some_and(|f| !f.is_empty()) {
        return Some(Some(ChatStreamItem::Done));
    }
    Some(None)
}

/// (delta.content, finish_reason) of one choice, or `None` when a field has the wrong type.
fn choice_of(choice: &Value) -> Option<(Option<String>, Option<String>)> {
    let choice = choice.as_object()?;
    let content = match choice.get("delta") {
        None | Some(Value::Null) => None,
        Some(Value::Object(delta)) => string_or_null(delta.get("content"))?,
        Some(_) => return None,
    };
    let finish = string_or_null(choice.get("finish_reason"))?;
    Some((content, finish))
}

fn string_or_null(value: Option<&Value>) -> Option<Option<String>> {
    match value {
        None | Some(Value::Null) => Some(None),
        Some(Value::String(text)) => Some(Some(text.clone())),
        Some(_) => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn chat_decoder_matches_the_swift_fixture() {
        let fx: Value =
            serde_json::from_str(include_str!("../../../../fixtures/chat-decoder.json")).unwrap();
        let cases = fx["cases"].as_array().unwrap();
        assert!(cases.len() >= 41, "fixture shrank to {} cases", cases.len());
        for case in cases {
            let name = case["name"].as_str().unwrap();
            let expected = match &case["expected"] {
                Value::Null => None,
                e => Some(match e["type"].as_str().unwrap() {
                    "delta" => ChatStreamItem::Delta(e["text"].as_str().unwrap().to_owned()),
                    "done" => ChatStreamItem::Done,
                    "error" => ChatStreamItem::Error(e["text"].as_str().unwrap().to_owned()),
                    other => panic!("{name}: unknown type {other}"),
                }),
            };
            assert_eq!(decode(case["data"].as_str().unwrap()), expected, "{name}");
        }
    }

    #[test]
    fn chat_decoder_bad_choice_beats_a_valid_error() {
        // Swift fails the whole chunk when any field is mistyped.
        let item = decode(r#"{"error":"boom","choices":{}}"#);
        assert_eq!(item, Some(ChatStreamItem::Error(UNREADABLE.to_owned())));
    }
}
