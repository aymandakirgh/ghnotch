//! OpenAI-compatible `/chat/completions` streaming, a port of `AIDispatcher.swift` and
//! `AIEndpoint.swift`.
//!
//! Privacy: nothing here logs. The prompt, the answer and the API key are never written to a
//! log, an error message or `Debug` output, and requests go only to the configured endpoint
//! (redirects are not followed, so the key cannot be forwarded to another host).
//!
//! Cancelling: drop the future returned by [`Dispatcher::stream`] (or abort the task running
//! it). That drops the response, and reqwest closes the socket.

use std::fmt;
use std::time::Duration;

use reqwest::header::{HeaderValue, ACCEPT, AUTHORIZATION, CONTENT_TYPE};
use reqwest::{redirect, Client, Url};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::chat_decoder::{self, ChatStreamItem};
use crate::sse::{SseEvent, SseParser};

/// User-configured AI backend. The API key is stored separately and never lives here.
#[derive(Debug, Clone, PartialEq, Eq, Default, Serialize, Deserialize)]
pub struct AiEndpoint {
    /// Base URL including the API version segment, e.g. `https://api.openai.com/v1`.
    #[serde(rename = "baseURL")]
    pub base_url: String,
    /// Model identifier, e.g. `gpt-4o-mini` or `llama3`.
    pub model: String,
}

/// Foundation's `.whitespaces`: spaces and tabs, not line breaks.
fn is_inline_space(c: char) -> bool {
    c == '\t' || (c.is_whitespace() && !matches!(c, '\n' | '\r' | '\u{b}' | '\u{c}' | '\u{85}' | '\u{2028}' | '\u{2029}'))
}

impl AiEndpoint {
    pub fn open_ai() -> Self {
        Self { base_url: "https://api.openai.com/v1".into(), model: "gpt-4o-mini".into() }
    }

    pub fn ollama() -> Self {
        Self { base_url: "http://localhost:11434/v1".into(), model: "llama3".into() }
    }

    /// The chat-completions URL, or `None` if `base_url` is empty or not an http(s) URL.
    pub fn chat_completions_url(&self) -> Option<Url> {
        let trimmed = self.base_url.trim_matches(is_inline_space);
        if trimmed.is_empty() {
            return None;
        }
        let base = trimmed.strip_suffix('/').unwrap_or(trimmed);
        let url = Url::parse(&format!("{base}/chat/completions")).ok()?;
        (matches!(url.scheme(), "http" | "https") && url.host_str().is_some()).then_some(url)
    }

    pub fn is_configured(&self) -> bool {
        !self.model.trim_matches(is_inline_space).is_empty() && self.chat_completions_url().is_some()
    }
}

/// Same messages as `AIDispatchError`, plus `Network` for transport failures.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum DispatchError {
    NotConfigured,
    InvalidUrl,
    Http(u16),
    EmptyResponse,
    Decoding,
    Stream(String),
    Network,
}

impl fmt::Display for DispatchError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::NotConfigured => f.write_str("No AI endpoint configured. Open Settings to add one."),
            Self::InvalidUrl => f.write_str("The endpoint URL is invalid."),
            Self::Http(code) => write!(f, "The server returned HTTP {code}."),
            Self::EmptyResponse => f.write_str("The model returned an empty response."),
            Self::Decoding => f.write_str(chat_decoder::UNREADABLE),
            Self::Stream(message) => f.write_str(message),
            Self::Network => f.write_str("Could not reach the server."),
        }
    }
}

impl std::error::Error for DispatchError {}

/// rustls (via reqwest's `rustls-no-provider`) needs a process-wide crypto provider before the
/// first client is built. With `tls-ring` (and in this crate's tests) it is installed here; an
/// app that picks another provider installs it before creating a [`Dispatcher`].
#[cfg(any(test, feature = "tls-ring"))]
fn install_tls_provider() {
    #[allow(deprecated)] // ring has no post-quantum key exchange; aws-lc-sys breaks the cross builds
    let provider = rustls::crypto::ring::default_provider();
    // Err means one is already installed, which is fine.
    let _ = provider.install_default();
}

#[cfg(not(any(test, feature = "tls-ring")))]
fn install_tls_provider() {}

pub struct Dispatcher {
    endpoint: AiEndpoint,
    api_key: String,
    client: Client,
}

impl fmt::Debug for Dispatcher {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Dispatcher").field("endpoint", &self.endpoint).field("api_key", &"<redacted>").finish()
    }
}

impl Dispatcher {
    pub fn new(endpoint: AiEndpoint, api_key: String) -> Self {
        install_tls_provider();
        let client = Client::builder()
            .redirect(redirect::Policy::none())
            .connect_timeout(Duration::from_secs(15))
            // Idle time between reads, like URLSession's 60 s request timeout.
            .read_timeout(Duration::from_secs(60))
            .build()
            .unwrap_or_default();
        Self { endpoint, api_key, client }
    }

    /// Streams the reply, calling `on_delta` for each piece of text as it arrives. A server that
    /// answers a non-SSE content type is decoded whole and delivered once. Dropping the returned
    /// future cancels the request.
    pub async fn stream(&self, prompt: &str, mut on_delta: impl FnMut(&str)) -> Result<(), DispatchError> {
        if !self.endpoint.is_configured() {
            return Err(DispatchError::NotConfigured);
        }
        let url = self.endpoint.chat_completions_url().ok_or(DispatchError::InvalidUrl)?;
        let body = json!({
            "model": self.endpoint.model,
            "messages": [{"role": "user", "content": prompt}],
            "stream": true,
        });
        let mut request = self
            .client
            .post(url)
            .header(CONTENT_TYPE, "application/json")
            .header(ACCEPT, "text/event-stream")
            .body(body.to_string());
        if !self.api_key.is_empty() {
            let mut value = HeaderValue::from_str(&format!("Bearer {}", self.api_key))
                .map_err(|_| DispatchError::NotConfigured)?;
            value.set_sensitive(true);
            request = request.header(AUTHORIZATION, value);
        }
        let mut response = request.send().await.map_err(|_| DispatchError::Network)?;
        let status = response.status();
        if !status.is_success() {
            return Err(DispatchError::Http(status.as_u16()));
        }
        let is_sse = response
            .headers()
            .get(CONTENT_TYPE)
            .and_then(|v| v.to_str().ok())
            .is_some_and(|v| v.to_ascii_lowercase().contains("text/event-stream"));

        if !is_sse {
            let mut data = Vec::new();
            while let Some(chunk) = response.chunk().await.map_err(|_| DispatchError::Network)? {
                data.extend_from_slice(&chunk);
            }
            on_delta(&decode_full_reply(&data)?);
            return Ok(());
        }

        let mut parser = SseParser::new();
        let mut yielded = false;
        // Ok(true) once the stream is finished (done reached); Err on a stream error.
        let mut handle = |events: Vec<SseEvent>| -> Result<bool, DispatchError> {
            for event in events {
                match chat_decoder::decode(&event.data) {
                    Some(ChatStreamItem::Delta(text)) => {
                        yielded = true;
                        on_delta(&text);
                    }
                    Some(ChatStreamItem::Done) => return Ok(true),
                    Some(ChatStreamItem::Error(message)) => return Err(DispatchError::Stream(message)),
                    None => {}
                }
            }
            Ok(false)
        };
        let mut finished = false;
        while let Some(chunk) = response.chunk().await.map_err(|_| DispatchError::Network)? {
            if handle(parser.feed(&chunk))? {
                finished = true;
                break;
            }
        }
        if !finished {
            handle(parser.finish())?;
        }
        if !yielded {
            return Err(DispatchError::EmptyResponse);
        }
        Ok(())
    }
}

fn decode_full_reply(data: &[u8]) -> Result<String, DispatchError> {
    let root: Value = serde_json::from_slice(data).map_err(|_| DispatchError::Decoding)?;
    let choices = root.get("choices").and_then(Value::as_array).ok_or(DispatchError::Decoding)?;
    let mut content = None;
    for (i, choice) in choices.iter().enumerate() {
        let message = choice.get("message").and_then(Value::as_object).ok_or(DispatchError::Decoding)?;
        let text = match message.get("content") {
            None | Some(Value::Null) => None,
            Some(Value::String(text)) => Some(text.as_str()),
            Some(_) => return Err(DispatchError::Decoding),
        };
        if i == 0 {
            content = text;
        }
    }
    let content = content.map(|c| c.trim_matches(char::is_whitespace)).unwrap_or("");
    if content.is_empty() {
        return Err(DispatchError::EmptyResponse);
    }
    Ok(content.to_owned())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
    use std::sync::{Arc, Mutex};
    use std::time::Instant;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    use tokio::net::{TcpListener, TcpStream};

    #[derive(Clone)]
    enum Mode {
        /// mock-sse.py: role chunk, `deltas` content events `delay` apart, finish, [DONE].
        Sse { deltas: usize, delay: Duration },
        Json(&'static str),
        Status(u16),
        Raw(&'static str, &'static str),
    }

    #[derive(Default)]
    struct Seen {
        request: Mutex<String>,
        written: AtomicUsize,
        closed: AtomicBool,
        connections: AtomicUsize,
    }

    const WORDS: [&str; 5] = ["The ", "notch ", "streams ", "every ", "word "];

    async fn serve(mode: Mode) -> (String, Arc<Seen>) {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let base = format!("http://{}/v1", listener.local_addr().unwrap());
        let seen = Arc::new(Seen::default());
        let shared = seen.clone();
        tokio::spawn(async move {
            loop {
                let Ok((socket, _)) = listener.accept().await else { return };
                shared.connections.fetch_add(1, Ordering::SeqCst);
                tokio::spawn(handle(socket, mode.clone(), shared.clone()));
            }
        });
        (base, seen)
    }

    async fn handle(mut socket: TcpStream, mode: Mode, seen: Arc<Seen>) {
        let _ = socket.set_nodelay(true);
        let mut raw = Vec::new();
        let mut buf = [0u8; 4096];
        let (head_end, length) = loop {
            let n = socket.read(&mut buf).await.unwrap_or(0);
            if n == 0 {
                return;
            }
            raw.extend_from_slice(&buf[..n]);
            if let Some(pos) = raw.windows(4).position(|w| w == b"\r\n\r\n") {
                let head = String::from_utf8_lossy(&raw[..pos]).to_ascii_lowercase();
                let length = head
                    .lines()
                    .find_map(|l| l.strip_prefix("content-length:"))
                    .and_then(|v| v.trim().parse::<usize>().ok())
                    .unwrap_or(0);
                break (pos + 4, length);
            }
        };
        while raw.len() < head_end + length {
            let n = socket.read(&mut buf).await.unwrap_or(0);
            if n == 0 {
                return;
            }
            raw.extend_from_slice(&buf[..n]);
        }
        *seen.request.lock().unwrap() = String::from_utf8_lossy(&raw).into_owned();

        match mode {
            Mode::Status(code) => {
                let _ = socket.write_all(format!("HTTP/1.0 {code} X\r\nContent-Length: 0\r\n\r\n").as_bytes()).await;
            }
            Mode::Json(body) => {
                let head = format!("HTTP/1.0 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n", body.len());
                let _ = socket.write_all(format!("{head}{body}").as_bytes()).await;
            }
            Mode::Raw(content_type, body) => {
                let head = format!("HTTP/1.0 200 OK\r\nContent-Type: {content_type}\r\n\r\n");
                let _ = socket.write_all(format!("{head}{body}").as_bytes()).await;
            }
            Mode::Sse { deltas, delay } => {
                let (mut rx, mut tx) = socket.into_split();
                // A client that drops the request closes the socket: read returns 0.
                let watcher = seen.clone();
                tokio::spawn(async move {
                    let mut b = [0u8; 64];
                    while rx.read(&mut b).await.unwrap_or(0) > 0 {}
                    watcher.closed.store(true, Ordering::SeqCst);
                });
                if tx.write_all(b"HTTP/1.0 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\n\r\n").await.is_err() {
                    return;
                }
                let event = |v: Value| format!("data: {v}\n\n");
                let mut out = vec![event(json!({"choices":[{"delta":{"role":"assistant"}}]}))];
                out.extend((0..deltas).map(|i| event(json!({"choices":[{"delta":{"content":WORDS[i % 5]}}]}))));
                out.push(event(json!({"choices":[{"delta":{},"finish_reason":"stop"}]})));
                out.push("data: [DONE]\n\n".into());
                for (i, piece) in out.iter().enumerate() {
                    if tx.write_all(piece.as_bytes()).await.is_err() || seen.closed.load(Ordering::SeqCst) {
                        return;
                    }
                    seen.written.fetch_add(1, Ordering::SeqCst);
                    if (1..=deltas).contains(&i) {
                        tokio::time::sleep(delay).await;
                    }
                }
            }
        }
    }

    fn endpoint(base: &str) -> AiEndpoint {
        AiEndpoint { base_url: base.into(), model: "test-model".into() }
    }

    async fn collect(base: &str, key: &str) -> (Vec<String>, Result<(), DispatchError>) {
        let dispatcher = Dispatcher::new(endpoint(base), key.into());
        let mut pieces = Vec::new();
        let result = dispatcher.stream("capital of France?", |p| pieces.push(p.to_owned())).await;
        (pieces, result)
    }

    #[tokio::test]
    async fn dispatcher_streams_deltas_incrementally() {
        let (base, seen) = serve(Mode::Sse { deltas: 10, delay: Duration::from_millis(30) }).await;
        let dispatcher = Dispatcher::new(endpoint(&base), "sk-test".into());
        let start = Instant::now();
        let mut arrivals: Vec<(Duration, usize)> = Vec::new();
        let mut text = String::new();
        dispatcher
            .stream("hi", |p| {
                arrivals.push((start.elapsed(), seen.written.load(Ordering::SeqCst)));
                text.push_str(p);
            })
            .await
            .unwrap();
        assert_eq!(arrivals.len(), 10);
        assert_eq!(text, WORDS.iter().cycle().take(10).copied().collect::<String>());
        // The first token shows up while the server still has most of the answer to send.
        assert!(arrivals[0].1 <= 3, "first delta arrived after {} server writes", arrivals[0].1);
        let spread = arrivals[9].0 - arrivals[0].0;
        assert!(spread >= Duration::from_millis(200), "deltas arrived in one burst: {spread:?}");
        let req = seen.request.lock().unwrap().clone();
        let lower = req.to_ascii_lowercase();
        assert!(req.starts_with("POST /v1/chat/completions "), "{req}");
        assert!(lower.contains("authorization: bearer sk-test"));
        assert!(lower.contains("accept: text/event-stream"));
        assert!(req.contains(r#""stream":true"#) && req.contains(r#""model":"test-model""#));
    }

    #[tokio::test]
    async fn dispatcher_cancel_closes_the_socket() {
        let (base, seen) = serve(Mode::Sse { deltas: 40, delay: Duration::from_millis(50) }).await;
        let dispatcher = Dispatcher::new(endpoint(&base), String::new());
        let task = tokio::spawn(async move {
            let _ = dispatcher.stream("hi", |_| {}).await;
        });
        tokio::time::sleep(Duration::from_millis(200)).await;
        assert!(!seen.closed.load(Ordering::SeqCst));
        task.abort();
        let _ = task.await;
        let deadline = Instant::now() + Duration::from_secs(2);
        while !seen.closed.load(Ordering::SeqCst) && Instant::now() < deadline {
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        assert!(seen.closed.load(Ordering::SeqCst), "server never saw the socket close");
        assert!(seen.written.load(Ordering::SeqCst) < 30, "server kept streaming after cancel");
        // No bearer header when the key is empty.
        assert!(!seen.request.lock().unwrap().to_ascii_lowercase().contains("authorization"));
    }

    #[tokio::test]
    async fn dispatcher_falls_back_to_a_json_body() {
        let json = r#"{"choices":[{"message":{"role":"assistant","content":"  Paris \n"}}]}"#;
        let (base, _) = serve(Mode::Json(json)).await;
        let (pieces, result) = collect(&base, "").await;
        assert_eq!((pieces, result), (vec!["Paris".to_owned()], Ok(())));
    }

    #[tokio::test]
    async fn dispatcher_json_fallback_errors_match_swift() {
        let (base, _) = serve(Mode::Json(r#"{"choices":[]}"#)).await;
        assert_eq!(collect(&base, "").await.1, Err(DispatchError::EmptyResponse));
        let (base, _) = serve(Mode::Json("nope")).await;
        assert_eq!(collect(&base, "").await.1, Err(DispatchError::Decoding));
    }

    #[tokio::test]
    async fn dispatcher_maps_http_errors() {
        for code in [401u16, 429, 500] {
            let (base, _) = serve(Mode::Status(code)).await;
            let (pieces, result) = collect(&base, "k").await;
            assert!(pieces.is_empty());
            let err = result.unwrap_err();
            assert_eq!(err, DispatchError::Http(code));
            assert_eq!(err.to_string(), format!("The server returned HTTP {code}."));
        }
    }

    #[tokio::test]
    async fn dispatcher_does_not_follow_redirects() {
        let (base, seen) = serve(Mode::Status(302)).await;
        assert_eq!(collect(&base, "k").await.1, Err(DispatchError::Http(302)));
        assert_eq!(seen.connections.load(Ordering::SeqCst), 1);
    }

    #[tokio::test]
    async fn dispatcher_error_event_after_deltas() {
        let body = "data: {\"choices\":[{\"delta\":{\"content\":\"a\"}}]}\r\n\r\ndata: {\"error\":{\"message\":\"boom\"}}\r\n\r\n";
        let (base, _) = serve(Mode::Raw("text/event-stream; charset=utf-8", body)).await;
        let (pieces, result) = collect(&base, "").await;
        assert_eq!(pieces, vec!["a".to_owned()]);
        assert_eq!(result, Err(DispatchError::Stream("boom".into())));
    }

    #[tokio::test]
    async fn dispatcher_flushes_an_unterminated_last_event() {
        let body = "data: {\"choices\":[{\"delta\":{\"content\":\"a\"}}]}\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"b\"}}]}";
        let (base, _) = serve(Mode::Raw("text/event-stream", body)).await;
        let (pieces, result) = collect(&base, "").await;
        assert_eq!((pieces, result), (vec!["a".to_owned(), "b".to_owned()], Ok(())));
    }

    #[tokio::test]
    async fn dispatcher_stops_at_done_and_empty_stream_is_an_error() {
        let body = "data: {\"choices\":[{\"delta\":{\"content\":\"a\"}}]}\n\ndata: [DONE]\n\ndata: {\"choices\":[{\"delta\":{\"content\":\"late\"}}]}\n\n";
        let (base, _) = serve(Mode::Raw("text/event-stream", body)).await;
        assert_eq!(collect(&base, "").await.0, vec!["a".to_owned()]);
        let (base, _) = serve(Mode::Raw("text/event-stream", "data: [DONE]\n\n")).await;
        assert_eq!(collect(&base, "").await.1, Err(DispatchError::EmptyResponse));
    }

    #[tokio::test]
    async fn dispatcher_rejects_unconfigured_and_invalid_endpoints() {
        let (_, result) = collect("", "").await;
        assert_eq!(result, Err(DispatchError::NotConfigured));
        let blank_model = Dispatcher::new(AiEndpoint { base_url: "http://127.0.0.1:1/v1".into(), model: " ".into() }, String::new());
        assert_eq!(blank_model.stream("x", |_| {}).await, Err(DispatchError::NotConfigured));
        // A scheme that is not http(s) never leaves the machine.
        let (_, result) = collect("file:///etc", "").await;
        assert_eq!(result, Err(DispatchError::NotConfigured));
        // Nothing listens on port 1.
        assert_eq!(collect("http://127.0.0.1:1/v1", "").await.1, Err(DispatchError::Network));
    }

    #[test]
    fn dispatcher_endpoint_url_normalisation() {
        let url = |s: &str| endpoint(s).chat_completions_url().map(|u| u.to_string());
        assert_eq!(url("https://api.openai.com/v1/").as_deref(), Some("https://api.openai.com/v1/chat/completions"));
        assert_eq!(url("  http://localhost:11434/v1 ").as_deref(), Some("http://localhost:11434/v1/chat/completions"));
        assert_eq!(url("https://x.test/v1//").as_deref(), Some("https://x.test/v1//chat/completions"));
        assert_eq!(url(""), None);
        let ep: AiEndpoint = serde_json::from_str(r#"{"baseURL":"http://h/v1","model":"m"}"#).unwrap();
        assert!(ep.is_configured());
    }

    #[test]
    fn dispatcher_debug_hides_the_key() {
        let d = Dispatcher::new(endpoint("http://h/v1"), "sk-super-secret".into());
        assert!(!format!("{d:?}").contains("sk-super-secret"));
    }
}
