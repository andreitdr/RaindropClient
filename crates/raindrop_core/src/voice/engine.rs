//! The call engine as a call uses it. Tests put one of their own in its place.

use std::sync::Arc;

use raindrop_media_api::{Command, Event};

use super::library::MediaEngine;
use crate::net::Pinner;

/// Told what the engine says, with the bytes beside it. Called from any thread.
pub type Says = Arc<dyn Fn(Event, &[u8]) + Send + Sync>;

#[derive(Clone, Debug, thiserror::Error)]
pub enum EngineError {
    #[error("Calls are not available: {0}")]
    NotLoaded(String),
    #[error("Calls are not available: this app and its call engine are of different versions.")]
    WrongVersion,
}

pub trait Engine: Send + Sync {
    fn say(&self, command: &Command, data: &[u8]);

    /// The server that its connections go to from now on.
    fn reach(&self, server: Option<Arc<Pinner>>);
}

/// Where an engine comes from.
pub trait Engines: Send + Sync {
    fn start(&self, says: Says) -> Result<Arc<dyn Engine>, EngineError>;
}

/// The real one, which is loaded with the first call.
pub struct MediaEngines;

impl Engines for MediaEngines {
    fn start(&self, says: Says) -> Result<Arc<dyn Engine>, EngineError> {
        Ok(Arc::new(MediaEngine::start(says)?))
    }
}
