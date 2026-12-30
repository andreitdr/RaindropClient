//! The pinned messages of a channel. The server knows which they are, and never what they say.

use std::sync::Arc;

use futures_util::future::BoxFuture;
use raindrop_proto::v1::{
    ChannelMessage, ListPinsRequest, PinMessageRequest, UnpinMessageRequest, server_event::Event,
};

use crate::{
    error::ApiResult,
    net::{Api, Updates},
    servers::followed::{Applied, Followed},
    tasks::Tasks,
    time::stamp_ms,
};

#[derive(Clone, Debug, PartialEq)]
pub struct Pin {
    pub message: ChannelMessage,
    pub pinned_by: String,
    pub pinned_at_ms: i64,
}

pub struct Pins {
    api: Api,
    list: Arc<Followed<Vec<Pin>>>,
}

impl Pins {
    pub(super) fn start(api: Api, channel: &str, updates: Updates, tasks: &Tasks) -> Self {
        let list = Arc::<Followed<Vec<Pin>>>::default();
        let (reading, id) = (api.clone(), channel.to_owned());
        let read = move || -> BoxFuture<'static, _> {
            let (api, channel_id) = (reading.clone(), id.clone());
            Box::pin(async move {
                let listed = api.list_pins(ListPinsRequest { channel_id }).await?;
                let pin = |pinned: raindrop_proto::v1::PinnedMessage| {
                    let pin = pinned.pin?;
                    Some(Pin {
                        message: pinned.message?,
                        pinned_by: pin.pinned_by,
                        pinned_at_ms: stamp_ms(pin.pinned_at.as_ref()),
                    })
                };
                Ok(listed.pins.into_iter().filter_map(pin).collect())
            })
        };
        let channel = channel.to_owned();
        let apply = move |_: &mut Vec<Pin>, event: &Event| match event {
            Event::PinsUpdated(pins) if pins.channel_id == channel => Applied::ReadAgain,
            _ => Applied::Nothing,
        };
        tasks.spawn(list.clone().follow(updates, read, apply));
        Self { api, list }
    }

    pub fn list(&self) -> &Followed<Vec<Pin>> {
        &self.list
    }

    pub fn has(&self, message: &str) -> bool {
        let list = self.list.watch();
        let list = list.borrow();
        list.ready()
            .is_some_and(|pins| pins.iter().any(|pin| pin.message.message_id == message))
    }

    pub async fn pin(&self, message: &str) -> ApiResult<()> {
        let request = PinMessageRequest {
            message_id: message.into(),
        };
        self.api.pin_message(request).await?;
        self.list.read_again();
        Ok(())
    }

    pub async fn unpin(&self, message: &str) -> ApiResult<()> {
        let request = UnpinMessageRequest {
            message_id: message.into(),
        };
        self.api.unpin_message(request).await?;
        self.list
            .change(|pins| pins.retain(|pin| pin.message.message_id != message));
        Ok(())
    }
}
