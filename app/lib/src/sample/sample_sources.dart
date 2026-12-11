/// The text of the sample pull request: "server: request timeouts and
/// structured errors" on a small Rust HTTP server with a TypeScript dashboard.
///
/// Each file is a unified whole-file view: one `' '`, `'+'` or `'-'` marker
/// per line (see `SampleBuilder`).
library;

import 'package:ygg_core/model.dart';

import 'sample_builder.dart';

/// All changed files of the sample.
const List<SampleFileSpec> sampleFiles = [
  SampleFileSpec('Cargo.toml', _cargo, language: 'toml', hasSymbols: false),
  SampleFileSpec(
    'assets/logo.png',
    '',
    status: FileStatus.modified,
    isBinary: true,
  ),
  SampleFileSpec('docs/timeouts.md', _docs, status: FileStatus.added),
  SampleFileSpec('src/auth.rs', _auth, language: 'rust'),
  SampleFileSpec('src/config.rs', _config, language: 'rust'),
  SampleFileSpec('src/main.rs', _main, language: 'rust'),
  SampleFileSpec('src/parse.rs', _parse, language: 'rust'),
  SampleFileSpec('src/server.rs', _server, language: 'rust'),
  SampleFileSpec('src/static_files.rs', _static, language: 'rust'),
  SampleFileSpec('web/src/api/client.ts', _client, language: 'typescript'),
  SampleFileSpec('web/src/api/types.ts', _types, language: 'typescript'),
  SampleFileSpec(
    'web/src/views/requests.ts',
    _requests,
    language: 'typescript',
  ),
];

const _cargo = r'''
 [package]
 name = "tinyhttp"
-version = "0.3.1"
+version = "0.4.0"
 edition = "2021"

 [dependencies]
+log = "0.4"
 thiserror = "1"
''';

const _docs = r'''
+# Timeouts
+
+Every connection gets a read timeout, configured with `timeout` in
+`server.conf` (default: 30 s). A request that is still being handled when the
+timeout expires is answered with `408 Request Timeout`.
+
+The dashboard retries failed requests twice before showing an error.
''';

const _main = r'''
 mod auth;
 mod config;
 mod error;
 mod parse;
 mod request;
 mod server;
 mod static_files;

 use server::Server;

 fn main() -> std::io::Result<()> {
-    let server = Server::bind("0.0.0.0:8080")?;
+    let config = config::load("server.conf").expect("invalid server.conf");
+    let server = Server::bind("0.0.0.0:8080", &config)?;
     server.run()
 }
''';

const _config = r'''
 use crate::error::ConfigError;

 /// A parsed configuration value.
 pub enum Value {
     Number(u64),
     Text(String),
     Array(Vec<Value>),
 }

 /// Loads `path` and parses it into a `Value` tree.
 pub fn load(path: &str) -> Result<Value, ConfigError> {
     let text = std::fs::read_to_string(path)?;
-    let (value, _) = parse_value(&text)?;
+    let (value, rest) = parse_value(text.trim_start())?;
+    if !rest.trim().is_empty() {
+        return Err(ConfigError::TrailingInput(rest.len()));
+    }
     Ok(value)
 }

 fn parse_value(input: &str) -> Result<(Value, &str), ConfigError> {
     match input.chars().next() {
-        Some('[') => parse_array(input),
+        Some('[') => parse_array(&input[1..]),
         Some('"') => parse_text(input),
         Some(c) if c.is_ascii_digit() => parse_number(input),
         _ => Err(ConfigError::Unexpected(input.len())),
     }
 }

 fn parse_array(mut input: &str) -> Result<(Value, &str), ConfigError> {
     let mut items = Vec::new();
-    input = &input[1..];
     loop {
         input = input.trim_start();
         if let Some(rest) = input.strip_prefix(']') {
             return Ok((Value::Array(items), rest));
         }
         let (item, rest) = parse_value(input)?;
         items.push(item);
-        input = rest.trim_start().strip_prefix(',').unwrap_or(rest);
+        input = rest.trim_start();
+        input = input.strip_prefix(',').unwrap_or(input);
     }
 }
''';

const _auth = r'''
 use crate::error::HttpError;
 use crate::request::{Header, Request};

 /// Rejects requests without a bearer token.
 pub fn authorize(req: &Request) -> Result<(), HttpError> {
-    let token = req.header("authorization").unwrap_or_default();
-    if !token.starts_with("Bearer ") {
+    let header = req.header("authorization").ok_or(HttpError::Unauthorized)?;
+    validate_header(header)?;
+    if !header.value.starts_with("Bearer ") {
         return Err(HttpError::Unauthorized);
     }
     Ok(())
 }
+
+/// Rejects header values with control characters (CR/LF injection).
+pub fn validate_header(header: &Header) -> Result<(), HttpError> {
+    if header.value.chars().any(|c| c.is_control() && c != '\t') {
+        return Err(HttpError::BadRequest("header value"));
+    }
+    Ok(())
+}
''';

const _parse = r'''
 use std::io::{BufRead, BufReader, Read};

+use crate::auth::validate_header;
 use crate::error::HttpError;
 use crate::request::{Header, Request};

 /// Parses the request line and headers from `stream`.
-pub fn parse_request(stream: &mut impl Read) -> Request {
+pub fn parse_request(stream: &mut impl Read) -> Result<Request, HttpError> {
     let mut reader = BufReader::new(stream);
     let mut line = String::new();
-    reader.read_line(&mut line).unwrap();
+    reader.read_line(&mut line)?;
     let mut parts = line.split_whitespace();
-    let method = parts.next().unwrap().to_owned();
-    let path = parts.next().unwrap().to_owned();
-    Request { method, path, headers: Vec::new() }
+    let method = parts.next().ok_or(HttpError::BadRequest("missing method"))?.to_owned();
+    let path = parts.next().ok_or(HttpError::BadRequest("missing path"))?.to_owned();
+    let headers = parse_headers(&mut reader)?;
+    Ok(Request { method, path, headers })
 }
+
+/// Reads `Name: value` lines up to the blank line that ends the head.
+fn parse_headers(reader: &mut impl BufRead) -> Result<Vec<Header>, HttpError> {
+    let mut headers = Vec::new();
+    loop {
+        let mut line = String::new();
+        reader.read_line(&mut line)?;
+        let line = line.trim_end();
+        if line.is_empty() {
+            return Ok(headers);
+        }
+        let (name, value) = line.split_once(':').ok_or(HttpError::BadRequest("malformed header line"))?;
+        let header = Header::new(name.trim(), value.trim());
+        validate_header(&header)?;
+        headers.push(header);
+    }
+}
''';

const _static = r'''
 use std::path::PathBuf;

 use crate::error::HttpError;
 use crate::request::{Request, Response};

 pub struct StaticFiles {
     root: PathBuf,
 }

 impl StaticFiles {
     /// Serves a file below `root`, refusing paths that escape it.
     pub fn handle(&self, req: &Request) -> Result<Response, HttpError> {
-        let path = self.root.join(&req.path[1..]);
+        let path = self.root.join(req.path.trim_start_matches('/'));
+        if !path.starts_with(&self.root) {
+            return Err(HttpError::Forbidden);
+        }
         let body = std::fs::read(&path).map_err(|_| HttpError::NotFound)?;
         Ok(Response::ok(body))
     }
 }
''';

const _server = r'''
 use std::io::{self, Write};
 use std::net::{TcpListener, TcpStream};
 use std::sync::Mutex;
+use std::time::{Duration, Instant};
 
 use crate::auth::authorize;
 use crate::error::HttpError;
 use crate::parse::parse_request;
 use crate::request::{Metrics, Request, Response, Route, Version};
 
 /// Bodies larger than this are streamed instead of buffered.
 const MAX_BUFFERED_BODY: usize = 64 * 1024;
 
 /// An HTTP/1.1 server bound to one address.
 pub struct Server {
     listener: TcpListener,
     routes: Vec<Route>,
     metrics: Mutex<Metrics>,
+    /// Upper bound for reading and handling one request.
+    timeout: Duration,
 }
 
 impl Server {
     /// Accepts connections until the listener is closed.
     pub fn run(&self) -> io::Result<()> {
         for stream in self.listener.incoming() {
-            let stream = stream?;
-            self.handle_request(stream);
+            let mut stream = stream?;
+            stream.set_read_timeout(Some(self.timeout))?;
+            if let Err(err) = self.handle_request(&mut stream) {
+                log::warn!("request failed: {err}");
+            }
         }
         self.shutdown()
     }
 
     /// Reads one request from `stream`, routes it and writes the response.
-    fn handle_request(&self, mut stream: TcpStream) {
-        let req = parse_request(&mut stream);
+    fn handle_request(&self, stream: &mut TcpStream) -> Result<(), HttpError> {
+        let started = Instant::now();
+        let req = parse_request(stream)?;
         let peer = stream
             .peer_addr()
             .map(|addr| addr.to_string())
             .unwrap_or_else(|_| "unknown".to_owned());
         log::debug!("{} {} from {}", req.method, req.path, peer);
 
         // Keep-alive is negotiated per request; HTTP/1.0 clients must opt in.
         let keep_alive = match req.header("connection") {
             Some(h) if h.value.eq_ignore_ascii_case("close") => false,
             Some(h) if h.value.eq_ignore_ascii_case("keep-alive") => true,
             _ => req.version >= Version::Http11,
         };
 
         // Large bodies are streamed; everything else is buffered.
         let content_length = req
             .header("content-length")
             .and_then(|h| h.value.parse::<usize>().ok())
             .unwrap_or(0);
         if content_length > MAX_BUFFERED_BODY {
             log::debug!("streaming {content_length} byte body from {peer}");
         }
 
         let mut metrics = self.metrics.lock().expect("metrics lock poisoned");
         metrics.requests += 1;
         metrics.bytes_in += content_length as u64;
         drop(metrics);
 
-        let resp = legacy_dispatch(&req);
+        let resp = self.route(&req)?;
+        if started.elapsed() > self.timeout {
+            return Err(HttpError::Timeout(started.elapsed()));
+        }
         let resp = if keep_alive {
             resp.with_header("connection", "keep-alive")
         } else {
             resp.with_header("connection", "close")
         };
-        resp.write_to(&mut stream).unwrap();
-        stream.flush().unwrap();
+        resp.write_to(stream)?;
+        stream.flush()?;
+        Ok(())
     }
 
     /// Finds the route for `req` and runs its handler.
     fn route(&self, req: &Request) -> Result<Response, HttpError> {
-        let route = self.routes.iter().find(|r| r.matches(req)).unwrap();
+        authorize(req)?;
+        let route = self
+            .routes
+            .iter()
+            .find(|r| r.matches(req))
+            .ok_or(HttpError::NotFound)?;
         route.entry.handle(req)
     }
 
     fn shutdown(&self) -> io::Result<()> {
+        log::info!("server stopped");
         Ok(())
     }
 }
-
-fn legacy_dispatch(req: &Request) -> Response {
-    match req.path.as_str() {
-        "/health" => Response::ok("up"),
-        _ => Response::not_found(),
-    }
-}
+
+#[cfg(test)]
+mod tests {
+    use super::*;
+
+    #[test]
+    fn slow_requests_time_out() {
+        let server = Server::bind_for_test(Duration::from_millis(5));
+        let mut stream = server.connect_slow();
+        let err = server.handle_request(&mut stream).unwrap_err();
+        assert!(matches!(err, HttpError::Timeout(_)));
+    }
+}
''';

const _client = r'''
 import type { RequestOptions } from "./types";
 
 export class ApiClient {
   constructor(private readonly baseUrl: string) {}
 
-  async fetchJson<T>(path: string): Promise<T> {
-    const res = await fetch(this.baseUrl + path);
+  async fetchJson<T>(path: string, options: RequestOptions = {}): Promise<T> {
+    const res = await retry(options.retries ?? 2, () =>
+      this.withTimeout(fetch(this.baseUrl + path), options.timeoutMs ?? 10_000),
+    );
     if (!res.ok) {
-      throw new Error("request failed");
+      throw new Error(`GET ${path} failed: ${res.status} ${res.statusText}\n`);
     }
     return (await res.json()) as T;
   }
+
+  private withTimeout<T>(work: Promise<T>, ms: number): Promise<T> {
+    return new Promise((resolve, reject) => {
+      const timer = setTimeout(() => reject(new Error(`timed out after ${ms} ms`)), ms);
+      work.then(resolve, reject).finally(() => clearTimeout(timer));
+    });
+  }
 }
+
+async function retry<T>(attempts: number, work: () => Promise<T>): Promise<T> {
+  for (let i = 1; ; i++) {
+    try {
+      return await work();
+    } catch (err) {
+      if (i >= attempts) throw err;
+    }
+  }
+}
''';

const _types = r'''
 export interface RequestOptions {
   signal?: AbortSignal;
+  /** Abort the request after this many milliseconds. */
+  timeoutMs?: number;
+  /** Attempts before giving up, including the first. */
+  retries?: number;
 }
 
 export interface RequestLog {
   method: string;
   path: string;
   status: number;
 }
''';

const _requests = r'''
 import { ApiClient } from "../api/client";
 import type { RequestLog } from "../api/types";
 
 export async function renderRequests(root: HTMLElement, apiClient: ApiClient) {
-  const logs = await apiClient.fetchJson<RequestLog[]>("/api/requests");
+  root.classList.add("loading");
+  const logs = await apiClient.fetchJson<RequestLog[]>("/api/requests", { timeoutMs: 5_000 });
+  root.classList.remove("loading");
   root.replaceChildren(...logs.map(renderRow));
 }
 
 function renderRow(log: RequestLog): HTMLElement {
   const row = document.createElement("tr");
   row.textContent = `${log.method} ${log.path} → ${log.status}`;
   return row;
 }
''';
