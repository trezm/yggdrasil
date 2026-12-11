/// A trait with supertraits.
pub trait Handler: Send + fmt::Debug {}

fn route<C: Context, T>(ctx: C, app: &mut App<R, T>, (x, y): (u8, u8)) {
    let server = Server::new();
    let bytes: Vec<u8> = Vec::<u8>::with_capacity(8);
    let point = geo::Point { x: 1, y: 2 };
    let built = Builder::new().finish();
    let shared: Arc<Mutex<State>> = make();
    let boxed: Box<dyn Handler> = make();
    let conn = Conn::from_url(url);
    for item in items {}
    if let Some(found) = lookup() {}
    let add = |a, b: u32| a + b;
    assert_eq!(parse(" a"), 1);
    provide!(jab, dyn AuthProvider, FakeAuthenticator::default());
    map_try!(load(), Err(_) => Error::not_found_error(context));
    assert!(self.ready() && list.iter().count() > 0, "{}", (a, b));
}

macro_rules! twice {
    ($e:expr) => { helper($e); helper($e) };
}

impl<T> Wrapper<T> {
    fn get(&self, key: T, fmt: &mut fmt::Formatter<'_>) {}
}

static REGISTRY: Mutex<Registry> = Mutex::new(Registry::EMPTY);
