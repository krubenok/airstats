use http_body_util::Full;
use hyper::body::Bytes;
use hyper::server::conn::http1;
use hyper::service::service_fn;
use hyper::{Request, Response, StatusCode};
use hyper_util::rt::{TokioIo, TokioTimer};
use serde::Serialize;
use std::convert::Infallible;
use std::io;
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::net::TcpListener;
use tokio::sync::{Mutex, Semaphore};

#[cfg(target_os = "macos")]
mod embedded;

#[cfg(target_os = "macos")]
#[path = "macos.rs"]
mod platform;
#[cfg(target_os = "linux")]
#[path = "linux.rs"]
mod platform;
#[cfg(windows)]
#[path = "windows.rs"]
mod platform;

#[derive(Default, Debug, Copy, Clone, PartialEq)]
struct Counters {
    busy: u64,
    total: u64,
}

impl Counters {
    fn since(self, prev: Self) -> Option<f64> {
        let busy = self.busy.checked_sub(prev.busy)?;
        let total = self.total.checked_sub(prev.total)?;
        (prev.total > 0 && total > 0 && busy <= total).then(|| busy as f64 / total as f64)
    }
}

fn used(total: u64, available: u64) -> Option<f64> {
    (total > 0 && available <= total).then(|| (total - available) as f64 / total as f64)
}

#[derive(Serialize)]
struct Snapshot {
    version: u8,
    os: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    cpu: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    memory: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    disk: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    uptime: Option<u64>,
}

impl Snapshot {
    fn new(os: &'static str) -> Self {
        Self {
            version: 1,
            os,
            cpu: None,
            memory: None,
            disk: None,
            uptime: None,
        }
    }
}

struct Sample {
    at: Instant,
    counters: Option<Counters>,
    json: Bytes,
}

type Cache = Mutex<Option<Sample>>;

// Hold the async lock across the cold baseline so simultaneous readers
// share one measurement. No timer is armed when there are no requests.
async fn sample(cache: &Cache) -> Bytes {
    let mut slot = cache.lock().await;
    if let Some(s) = slot
        .as_ref()
        .filter(|s| s.at.elapsed() < Duration::from_secs(2))
    {
        return s.json.clone();
    }
    #[cfg(target_os = "macos")]
    let local = platform::local_cpu();
    #[cfg(not(target_os = "macos"))]
    let local: Option<f64> = None;
    let (counters, cpu) = if local.is_some() {
        (None, local)
    } else {
        let prev = match slot.as_ref() {
            Some(s) if s.at.elapsed() <= Duration::from_secs(30) && s.counters.is_some() => {
                s.counters
            }
            _ => {
                let baseline = platform::cpu();
                tokio::time::sleep(Duration::from_millis(200)).await;
                baseline
            }
        };
        let counters = platform::cpu();
        (counters, counters.zip(prev).and_then(|(b, a)| b.since(a)))
    };
    let mut data = platform::collect();
    data.cpu = cpu;
    let json = Bytes::from(serde_json::to_vec(&data).expect("numeric snapshot"));
    *slot = Some(Sample {
        at: Instant::now(),
        counters,
        json: json.clone(),
    });
    json
}

fn allowed<B>(req: &Request<B>) -> bool {
    let headers = req.headers();
    req.method() == "GET"
        && req.uri() == "/v1/stats"
        && headers.get("x-airstats").is_some_and(|v| v == "1")
        && headers.get_all("x-airstats").iter().count() == 1
        && !headers.contains_key("origin")
        && !headers.contains_key("transfer-encoding")
        && headers.get("content-length").is_none_or(|v| v == "0")
}

async fn serve(listener: TcpListener) -> io::Result<()> {
    let cache = Arc::new(Cache::default());
    let connections = Arc::new(Semaphore::new(64));
    loop {
        let permit = connections.clone().acquire_owned().await.unwrap();
        let (socket, _) = match listener.accept().await {
            Ok(pair) => pair,
            Err(_) => {
                tokio::time::sleep(Duration::from_millis(250)).await;
                continue;
            }
        };
        let cache = cache.clone();
        tokio::spawn(async move {
            let _permit = permit;
            let service = service_fn(move |request| {
                let cache = cache.clone();
                async move {
                    let response = if allowed(&request) {
                        Response::builder()
                            .header("Content-Type", "application/json")
                            .header("Cache-Control", "no-store")
                            .header("X-Content-Type-Options", "nosniff")
                            .body(Full::new(sample(&cache).await))
                    } else {
                        Response::builder()
                            .status(StatusCode::NOT_FOUND)
                            .header("Connection", "close")
                            .body(Full::new(Bytes::new()))
                    };
                    Ok::<_, Infallible>(response.unwrap())
                }
            });
            let conn = http1::Builder::new()
                .timer(TokioTimer::new())
                .header_read_timeout(Duration::from_secs(20))
                .max_buf_size(8192)
                .serve_connection(TokioIo::new(socket), service);
            // Bound writes to clients that stop reading, even with pipelining.
            let _ = tokio::time::timeout(Duration::from_secs(300), conn).await;
        });
    }
}

fn bind() -> io::Result<(tokio::runtime::Runtime, TcpListener)> {
    let rt = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()?;
    let listener = rt.block_on(TcpListener::bind("127.0.0.1:9473"))?;
    Ok((rt, listener))
}

pub fn run() -> io::Result<()> {
    let (rt, listener) = bind()?;
    println!("Listening on http://127.0.0.1:9473");
    rt.block_on(serve(listener))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn counters() {
        assert_eq!(used(0, 0), None);
        assert_eq!(used(1, 2), None);
        assert_eq!(used(10, 4), Some(0.6));
        let prev = Counters {
            busy: 20,
            total: 100,
        };
        for (busy, total) in [(20, 100), (19, 150), (22, 101), (0, 1)] {
            assert_eq!(Counters { busy, total }.since(prev), None);
        }
        assert_eq!(
            Counters {
                busy: 30,
                total: 140
            }
            .since(prev),
            Some(0.25)
        );
    }

    #[test]
    fn request_boundary() {
        let valid = || Request::get("/v1/stats").header("X-AirStats", "1");
        assert!(allowed(&valid().body(()).unwrap()));
        for req in [
            Request::post("/v1/stats").header("X-AirStats", "1"),
            Request::get("/v1/stats"),
            Request::get("/v1/stats?details").header("X-AirStats", "1"),
            Request::get("/").header("X-AirStats", "1"),
            valid().header("Origin", "https://example.com"),
            valid().header("Content-Length", "1"),
            valid().header("Transfer-Encoding", "chunked"),
            valid().header("X-AirStats", "1"),
        ] {
            assert!(!allowed(&req.body(()).unwrap()));
        }
    }

    #[tokio::test(flavor = "current_thread")]
    async fn coalesces_cold_requests_and_refreshes() {
        let cache = Cache::default();
        let (a, b) = tokio::join!(sample(&cache), sample(&cache));
        assert_eq!(a.as_ptr(), b.as_ptr());
        let value: serde_json::Value = serde_json::from_slice(&a).unwrap();
        assert_eq!(value["version"], 1);
        assert!(value["uptime"].is_number());
        for key in ["cpu", "disk", "memory"] {
            assert!((0.0..=1.0).contains(&value[key].as_f64().unwrap()));
        }
        cache.lock().await.as_mut().unwrap().at -= Duration::from_secs(3);
        assert_ne!(sample(&cache).await.as_ptr(), a.as_ptr());
    }
}
