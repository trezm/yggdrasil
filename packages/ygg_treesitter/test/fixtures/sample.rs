//! Crate docs are not attached to anything.

use std::fmt;

/// A server.
#[derive(Debug, Clone)]
pub struct Server<T> {
    /// The name.
    name: String,
    inner: T,
}

impl<T: Clone> Server<T> {
    /// Creates a server.
    pub fn new(name: &str) -> Self {
        let inner = helper::<T>();
        Self { name: name.to_string(), inner }
    }

    #[inline]
    fn handle(&self, req: Request) -> Response {
        let parsed = parse(req);
        self.router.route(parsed).finish();
        crate::util::log!("handled");
        Self::new("x");
        println!("done");
        let add = |a: i32| a + 1;
        fn local() {}
        local();
        add(1)
    }
}

impl<'a, T> fmt::Display for &'a mut Server<T> {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}", self.name)
    }
}

pub trait Handler {
    fn handle(&self);

    fn describe(&self) -> String {
        String::new()
    }
}

// Section comment.

mod util {
    macro_rules! log {
        ($msg:expr) => {};
    }

    pub const LIMIT: usize = 10;
    static COUNTER: u32 = 0;
    pub type Id = u64;

    pub enum Kind { A, B }

    pub fn free() {
        x.y().z::<u8>();
    }
}
