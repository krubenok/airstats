// The Mac app loads the dylib on first opt-in. No runtime or thread exists
// between stop and start. No allocator-owned data crosses the C ABI.
use std::{io, sync::Mutex, thread};
use tokio::sync::oneshot;

struct Server {
    stop: oneshot::Sender<()>,
    worker: thread::JoinHandle<()>,
}

static SERVER: Mutex<Option<Server>> = Mutex::new(None);

fn start() -> io::Result<()> {
    let mut slot = SERVER
        .lock()
        .map_err(|_| io::Error::other("server unavailable"))?;
    if slot.is_some() {
        return Err(io::ErrorKind::AddrInUse.into());
    }
    // Bind before returning so Swift reports success only for a live listener.
    let (runtime, listener) = super::bind()?;
    super::platform::clear_local();
    let (stop, shutdown) = oneshot::channel();
    let worker = thread::Builder::new()
        .name("AirStats sharing".into())
        .spawn(move || {
            runtime.block_on(async {
                tokio::select! {
                    biased;
                    _ = shutdown => {}
                    _ = super::serve(listener) => {}
                }
            });
            // Dropping this single-thread runtime cancels all pending connections,
            // including clients waiting for their first 200 ms measurement.
        })?;
    *slot = Some(Server { stop, worker });
    Ok(())
}

#[no_mangle]
pub extern "C" fn airstats_start_v1() -> i32 {
    match std::panic::catch_unwind(start) {
        Ok(Ok(())) => 0,
        Ok(Err(e)) if e.kind() == io::ErrorKind::AddrInUse => 1,
        _ => 2,
    }
}

#[no_mangle]
pub extern "C" fn airstats_stop_v1() {
    let _ = std::panic::catch_unwind(|| {
        let mut slot = SERVER.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(server) = slot.take() {
            let _ = server.stop.send(());
            let _ = server.worker.join();
        }
    });
}
