//! One server in the person's list, for as long as it is there: opens its session, opens a new one when that ends,
//! and stops where only the person can help.

use std::{
    sync::Arc,
    time::{Duration, SystemTime},
};

use parking_lot::Mutex;
use tokio::{
    sync::{mpsc, watch},
    time::{Instant, sleep, sleep_until},
};

use super::{
    OpenServer, ServerSession,
    shared::Shared,
    sign_in::{Answers, SignInError},
};
use crate::{error::ApiError, identity::authenticator, net::StreamStatus};

/// A server that ends every session at once is asked no more often than this.
const SHORTEST_SESSION: Duration = Duration::from_secs(2);
/// After a wait is over by this device's clock, as the server's may be a little behind.
const SPARE: Duration = Duration::from_secs(5);

/// How things stand with one server.
#[derive(Clone)]
pub struct Standing {
    pub connection: Connection,
    /// Whether another try is under way.
    pub trying: bool,
}

#[derive(Clone)]
pub enum Connection {
    /// The app has just started.
    New,
    Open(Arc<OpenServer>),
    /// The server said nothing about the person: it could not be reached, or something on this device failed.
    Failed(Arc<SignInError>),
    /// The server answered, and this device cannot sign in by itself.
    SignedOut(ApiError),
}

enum Order {
    TryAgain,
    /// Like that, and also when another try is under way: it began before what this is because of.
    Reopen,
    /// The person helped, and this came of it.
    Signed(Result<Box<ServerSession>, ApiError>),
}

pub struct Server {
    id: String,
    shared: Arc<Shared>,
    standing: watch::Sender<Standing>,
    /// Whether the person has opened it since the app started. Until then it is followed without showing them online.
    opened: Mutex<bool>,
    orders: mpsc::UnboundedSender<Order>,
}

type Orders = mpsc::UnboundedReceiver<Order>;

impl Server {
    /// The server and what keeps it open, which has to be run. It goes on with `session`, or opens one.
    pub(crate) fn new(
        id: String,
        shared: Arc<Shared>,
        session: Option<ServerSession>,
    ) -> (Arc<Self>, impl Future<Output = ()> + Send + 'static) {
        let (orders, received) = mpsc::unbounded_channel();
        if let Some(session) = session {
            let _ = orders.send(Order::Signed(Ok(session.into())));
        }
        let standing = Standing {
            connection: Connection::New,
            trying: true,
        };
        let server = Arc::new(Self {
            id,
            shared,
            standing: watch::Sender::new(standing),
            opened: Mutex::new(false),
            orders,
        });
        (server.clone(), server.run(received))
    }

    pub fn id(&self) -> &str {
        &self.id
    }

    pub fn standing(&self) -> watch::Receiver<Standing> {
        self.standing.subscribe()
    }

    /// The session, if one is open.
    pub fn open(&self) -> Option<Arc<OpenServer>> {
        match &self.standing.borrow().connection {
            Connection::Open(open) => Some(open.clone()),
            _ => None,
        }
    }

    /// The person is looking at it. From here on, until the app is closed, they are online there.
    pub fn show(&self) {
        *self.opened.lock() = true;
        if let Some(open) = self.open() {
            open.events.set_visible(true);
        }
    }

    /// The app is back in front: anything may have changed while it was not looking.
    pub fn catch_up(&self) {
        if let Some(open) = self.open() {
            open.events.resubscribe();
        }
    }

    pub fn try_again(&self) {
        self.order(Order::TryAgain);
    }

    /// Opens another session in the place of the one there is, or is being opened now.
    pub(crate) fn reopen(&self) {
        self.order(Order::Reopen);
    }

    /// Signs in with what only the person can supply. What is wanted next may be something else than before.
    pub async fn sign_in(&self, answers: Answers<'_>) -> Result<(), SignInError> {
        let signed = self.shared.sessions.sign_in_with(&self.id, answers).await;
        self.settle(signed)
    }

    /// Makes new keys for a device whose old ones the server refuses for good. The messages kept here are gone.
    pub async fn start_over(&self) -> Result<(), SignInError> {
        self.shared.list.renew_store(&self.id).await?;
        self.sign_in(Answers::default()).await
    }

    fn settle(&self, signed: Result<ServerSession, SignInError>) -> Result<(), SignInError> {
        match signed {
            Ok(session) => self.order(Order::Signed(Ok(session.into()))),
            Err(SignInError::Api(error)) => {
                self.order(Order::Signed(Err(error.clone())));
                return Err(error.into());
            }
            Err(error) => return Err(error),
        }
        Ok(())
    }

    /// Whether an authenticator code is what stands between this device and the account.
    pub fn wants_code(&self) -> bool {
        let standing = self.standing.borrow();
        matches!(&standing.connection, Connection::SignedOut(error) if authenticator::is_wanted_by(&error.code))
    }

    /// Starts this device's wait to be let in without an authenticator code. Once it is over, the session opens by
    /// itself.
    pub async fn request_recovery(&self) -> Result<SystemTime, SignInError> {
        let ends = self.shared.sessions.request_recovery(&self.id).await?;
        let waiting = ApiError::new("recovery_pending", "This device is waiting to be added.");
        self.order(Order::Signed(Err(waiting)));
        Ok(ends)
    }

    /// Goes on with a session that adding the server again has just made.
    pub(crate) fn take(&self, session: ServerSession) {
        self.order(Order::Signed(Ok(session.into())));
    }

    fn order(&self, order: Order) {
        // Nobody listens once the server is off this device.
        let _ = self.orders.send(order);
    }

    async fn run(self: Arc<Self>, mut orders: Orders) {
        let mut next = orders.try_recv().unwrap_or(Order::TryAgain);
        loop {
            let opened = match next {
                Order::Signed(signed) => signed.map_err(SignInError::from),
                Order::TryAgain | Order::Reopen => {
                    self.standing.send_modify(|standing| standing.trying = true);
                    let opened = self.shared.sessions.open(&self.id).await;
                    // What was asked for meanwhile is this, unless the person got in themselves.
                    let mut signed = None;
                    let mut is_outdated = false;
                    while let Ok(order) = orders.try_recv() {
                        match order {
                            Order::Signed(Ok(session)) => signed = Some(session),
                            Order::Reopen => is_outdated = true,
                            Order::Signed(Err(_)) | Order::TryAgain => {}
                        }
                    }
                    if is_outdated {
                        next = Order::Reopen;
                        continue;
                    }
                    signed.map_or_else(|| opened.map(Box::new), Ok)
                }
            };
            next = match opened {
                Ok(session) => self.stay_open(*session, &mut orders).await,
                Err(error) => self.wait_for_help(error, &mut orders).await,
            };
        }
    }

    async fn stay_open(&self, session: ServerSession, orders: &mut Orders) -> Order {
        let started = Instant::now();
        let opened = *self.opened.lock();
        let open = OpenServer::start(self.shared.clone(), session, opened);
        self.change(Connection::Open(open.clone()));
        // Opened by the person in between.
        open.events.set_visible(*self.opened.lock());
        let mut status = open.events.status();
        let next = loop {
            tokio::select! {
                order = orders.recv() => break order.unwrap_or(Order::TryAgain),
                _ = status.changed() => {}
            }
            let now = *status.borrow_and_update();
            let is_over = match now {
                StreamStatus::SessionEnded => true,
                // The owner renewed it, or something else answers in its place: then the stream goes on trying.
                StreamStatus::OtherCertificate => {
                    let followed = self.shared.sessions.follow_certificate_change(&self.id).await;
                    followed.is_ok()
                }
                StreamStatus::Live | StreamStatus::Down => false,
            };
            if is_over {
                sleep(SHORTEST_SESSION.saturating_sub(started.elapsed())).await;
                break Order::TryAgain;
            }
        };
        open.stop();
        next
    }

    async fn wait_for_help(&self, error: SignInError, orders: &mut Orders) -> Order {
        log::info!("{}: not signed in: {error}", self.id);
        let mut until = None;
        self.change(match error {
            SignInError::Api(error) if !error.is_network() => {
                if error.is("recovery_pending") {
                    until = self.shared.sessions.recovery_wait(&self.id);
                }
                Connection::SignedOut(error)
            }
            error => Connection::Failed(error.into()),
        });
        let left = until.and_then(|until| until.duration_since(SystemTime::now()).ok());
        let over = left.map(|left| Instant::now() + left + SPARE);
        tokio::select! {
            order = orders.recv() => order.unwrap_or(Order::TryAgain),
            () = async { sleep_until(over.unwrap_or_else(Instant::now)).await }, if over.is_some() => Order::TryAgain,
        }
    }

    fn change(&self, connection: Connection) {
        self.standing.send_replace(Standing {
            connection,
            trying: false,
        });
    }
}
