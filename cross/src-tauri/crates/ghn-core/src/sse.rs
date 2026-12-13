//! Incremental Server-Sent Events parser, a byte-level port of `SSEParser.swift`.
//!
//! Feed it arbitrary byte chunks (split anywhere, including inside a UTF-8 sequence or between
//! CR and LF) and collect the events completed so far. Tested on `fixtures/sse.json`, which the
//! Swift implementation generated.

/// One dispatched Server-Sent Event.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SseEvent {
    pub event: Option<String>,
    /// All `data:` lines of the event joined with "\n".
    pub data: String,
    pub id: Option<String>,
}

#[derive(Debug, Default)]
pub struct SseParser {
    buffer: Vec<u8>,
    data_lines: Vec<String>,
    event_name: Option<String>,
    last_id: Option<String>,
}

impl SseParser {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn feed(&mut self, chunk: &[u8]) -> Vec<SseEvent> {
        self.buffer.extend_from_slice(chunk);
        self.drain(false)
    }

    /// End of stream: processes an unterminated last line and dispatches a pending event that
    /// never got its blank line.
    pub fn finish(&mut self) -> Vec<SseEvent> {
        let mut events = self.drain(true);
        if let Some(event) = self.dispatch() {
            events.push(event);
        }
        events
    }

    fn drain(&mut self, last: bool) -> Vec<SseEvent> {
        let mut events = Vec::new();
        let mut start = 0;
        let mut index = 0;
        // Taken out so `process` can borrow `self` mutably while we walk the bytes.
        let buffer = std::mem::take(&mut self.buffer);
        while index < buffer.len() {
            let byte = buffer[index];
            if byte != 0x0A && byte != 0x0D {
                index += 1;
                continue;
            }
            // A trailing CR may be the first half of CRLF: wait for more bytes.
            if byte == 0x0D && index + 1 == buffer.len() && !last {
                break;
            }
            let mut next = index + 1;
            if byte == 0x0D && next < buffer.len() && buffer[next] == 0x0A {
                next += 1;
            }
            if let Some(event) = self.process(&buffer[start..index]) {
                events.push(event);
            }
            start = next;
            index = next;
        }
        let rest = &buffer[start..];
        if last && !rest.is_empty() {
            if let Some(event) = self.process(rest) {
                events.push(event);
            }
        } else {
            self.buffer = rest.to_vec();
        }
        events
    }

    fn process(&mut self, bytes: &[u8]) -> Option<SseEvent> {
        if bytes.is_empty() {
            return self.dispatch();
        }
        if bytes[0] == b':' {
            return None;
        }
        let (field, mut value) = match bytes.iter().position(|&b| b == b':') {
            Some(colon) => (&bytes[..colon], &bytes[colon + 1..]),
            None => (bytes, &bytes[bytes.len()..]),
        };
        if value.first() == Some(&b' ') {
            value = &value[1..];
        }
        // Invalid UTF-8 becomes U+FFFD, as `String(decoding:as:)` does.
        let text = || String::from_utf8_lossy(value).into_owned();
        match field {
            b"data" => self.data_lines.push(text()),
            b"event" => self.event_name = Some(text()),
            b"id" => self.last_id = Some(text()),
            _ => {}
        }
        None
    }

    fn dispatch(&mut self) -> Option<SseEvent> {
        let lines = std::mem::take(&mut self.data_lines);
        let event = self.event_name.take();
        if lines.is_empty() {
            return None;
        }
        Some(SseEvent { event, data: lines.join("\n"), id: self.last_id.clone() })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use base64::Engine;
    use serde_json::Value;

    fn fixture() -> Value {
        serde_json::from_str(include_str!("../../../../fixtures/sse.json")).unwrap()
    }

    fn opt(v: &Value) -> Option<String> {
        v.as_str().map(str::to_owned)
    }

    fn events(v: &Value) -> Vec<SseEvent> {
        v.as_array()
            .unwrap()
            .iter()
            .map(|e| SseEvent {
                event: opt(&e["event"]),
                data: e["data"].as_str().unwrap().to_owned(),
                id: opt(&e["id"]),
            })
            .collect()
    }

    #[test]
    fn sse_matches_the_swift_fixture() {
        let fx = fixture();
        let cases = fx["cases"].as_array().unwrap();
        assert!(cases.len() >= 40, "fixture shrank to {} cases", cases.len());
        for case in cases {
            let name = case["name"].as_str().unwrap();
            let mut parser = SseParser::new();
            let chunks = case["chunks"].as_array().unwrap();
            let per_chunk = case["perChunk"].as_array().unwrap();
            assert_eq!(chunks.len(), per_chunk.len(), "{name}");
            for (i, chunk) in chunks.iter().enumerate() {
                let bytes = base64::engine::general_purpose::STANDARD
                    .decode(chunk.as_str().unwrap())
                    .unwrap();
                assert_eq!(parser.feed(&bytes), events(&per_chunk[i]), "{name}, chunk {i}");
            }
            if case["finish"].as_bool().unwrap() {
                assert_eq!(parser.finish(), events(&case["finishEvents"]), "{name}, finish");
            }
        }
    }

    #[test]
    fn sse_byte_at_a_time_equals_whole() {
        let body = b"event: x\r\ndata: one\r\ndata: t\xc3\xa8\r\n\r\n: ping\ndata: \xf0\x9f\x98\x80\n\ndata: tail";
        let mut whole = SseParser::new();
        let mut expected = whole.feed(body);
        expected.extend(whole.finish());
        let mut bytewise = SseParser::new();
        let mut got = Vec::new();
        for b in body {
            got.extend(bytewise.feed(&[*b]));
        }
        got.extend(bytewise.finish());
        assert_eq!(got, expected);
        assert_eq!(got.len(), 3);
        assert_eq!(got[0].data, "one\ntè");
    }

    #[test]
    fn sse_unterminated_event_is_dispatched_only_by_finish() {
        let mut p = SseParser::new();
        assert!(p.feed(b"data: last").is_empty());
        let out = p.finish();
        assert_eq!(out.len(), 1);
        assert_eq!(out[0].data, "last");
        assert!(p.finish().is_empty());
    }
}
