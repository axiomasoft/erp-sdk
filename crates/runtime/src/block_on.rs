//! Safe std-only `Future` executor for synchronous harnesses and unit tests (`zero unsafe`).

use std::future::Future;
use std::pin::pin;
use std::sync::{Arc, Condvar, Mutex};
use std::task::{Context, Poll, Wake, Waker};

struct Parker {
    state: Mutex<bool>,
    condvar: Condvar,
}

impl Parker {
    fn new() -> Arc<Self> {
        Arc::new(Self {
            state: Mutex::new(false),
            condvar: Condvar::new(),
        })
    }

    fn park(&self) {
        let Ok(mut notified) = self.state.lock() else {
            return;
        };
        while !*notified {
            match self.condvar.wait(notified) {
                Ok(guard) => notified = guard,
                Err(_) => return,
            }
        }
        *notified = false;
    }
}

impl Wake for Parker {
    fn wake(self: Arc<Self>) {
        self.wake_by_ref();
    }

    fn wake_by_ref(self: &Arc<Self>) {
        if let Ok(mut notified) = self.state.lock() {
            *notified = true;
            self.condvar.notify_one();
        }
    }
}

/// Polls `fut` to completion on the current thread without requiring Tokio or `unsafe`.
pub fn block_on_sync<F: Future>(fut: F) -> F::Output {
    let parker = Parker::new();
    let waker = Waker::from(Arc::clone(&parker));
    let mut cx = Context::from_waker(&waker);
    let mut pinned = pin!(fut);
    loop {
        if let Poll::Ready(output) = pinned.as_mut().poll(&mut cx) {
            return output;
        }
        parker.park();
    }
}
