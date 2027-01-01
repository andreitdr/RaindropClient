//! Following a server's channels, and changing them.

use std::{collections::BTreeSet, sync::Arc};

use raindrop_proto::v1::{
    ArrangeChannelsRequest, BlockMemberRequest, CategoryPlacement, ChannelLayout, CreateCategoryRequest,
    CreateChannelRequest, DeleteCategoryRequest, DeleteChannelRequest, ListBlockedRequest, ListChannelsRequest,
    OpenDirectRequest, RenameCategoryRequest, RenameChannelRequest, SetChannelTopicRequest,
    SetDisappearingMessagesRequest, UnblockMemberRequest, server_event::Event,
};

use super::{Category, Channel, ChannelKind, ChannelList};
use crate::{
    error::ApiResult,
    net::{Api, Updates},
    servers::followed::{Applied, Followed, changes_permissions},
    tasks::Tasks,
};

/// The channels of one server. What the person changes shows at once, and comes back to everybody as an event.
pub struct Channels {
    api: Api,
    list: Arc<Followed<ChannelList>>,
}

impl Channels {
    pub(crate) fn start(api: Api, updates: Updates, tasks: &Tasks) -> Self {
        let list = Arc::<Followed<ChannelList>>::default();
        let reading = api.clone();
        let read = move || -> futures_util::future::BoxFuture<'static, _> {
            let api = reading.clone();
            Box::pin(async move { read(&api).await })
        };
        tasks.spawn(list.clone().follow(updates, read, apply));
        Self { api, list }
    }

    pub fn list(&self) -> &Followed<ChannelList> {
        &self.list
    }

    /// Returns the new channel's id.
    pub async fn create(&self, name: &str, kind: ChannelKind) -> ApiResult<String> {
        let request = CreateChannelRequest {
            name: name.into(),
            r#type: kind.wire_name().into(),
        };
        let made = self.api.create_channel(request).await?;
        Ok(self.put(made.channel))
    }

    pub async fn rename(&self, id: &str, name: &str) -> ApiResult<()> {
        let request = RenameChannelRequest {
            channel_id: id.into(),
            name: name.into(),
        };
        self.put(self.api.rename_channel(request).await?.channel);
        Ok(())
    }

    pub async fn delete(&self, id: &str) -> ApiResult<()> {
        let request = DeleteChannelRequest { channel_id: id.into() };
        self.api.delete_channel(request).await?;
        self.list
            .change(|list| list.channels.retain(|channel| channel.id != id));
        Ok(())
    }

    /// An empty topic is none.
    pub async fn set_topic(&self, id: &str, topic: &str) -> ApiResult<()> {
        let request = SetChannelTopicRequest {
            channel_id: id.into(),
            topic: topic.into(),
        };
        self.put(self.api.set_channel_topic(request).await?.channel);
        Ok(())
    }

    /// `None` for messages that stay.
    pub async fn set_disappearing(&self, id: &str, after_seconds: Option<u32>) -> ApiResult<()> {
        let request = SetDisappearingMessagesRequest {
            channel_id: id.into(),
            seconds: after_seconds.unwrap_or_default(),
        };
        self.put(self.api.set_disappearing_messages(request).await?.channel);
        Ok(())
    }

    /// The channel for direct messages with a member, which is made the first time. Returns its id.
    pub async fn open_direct(&self, user_id: &str) -> ApiResult<String> {
        let request = OpenDirectRequest {
            user_id: user_id.into(),
        };
        let opened = self.api.open_direct(request).await?;
        Ok(self.put(opened.channel))
    }

    /// Moves a channel to a category, in front of `before` or to the end. It is shown there at once, and goes back if
    /// the server refuses.
    pub async fn move_channel(&self, id: &str, category: Option<&str>, before: Option<&str>) -> ApiResult<()> {
        let Some(earlier) = self.list.get() else {
            return Ok(());
        };
        let channels = earlier.placements(id, category, before);
        if channels.is_empty() {
            return Ok(());
        }
        let _ahead = self.list.ahead();
        self.list.change(|list| list.place(&channels));
        let request = ArrangeChannelsRequest {
            channels,
            ..Default::default()
        };
        match self.api.arrange_channels(request).await {
            Ok(arranged) => {
                self.take_layout(arranged.layout.unwrap_or_default());
                Ok(())
            }
            Err(error) => {
                self.list.change(|list| *list = earlier);
                // Whatever happened meanwhile is not in what was there before.
                self.list.read_again();
                Err(error)
            }
        }
    }

    pub async fn create_category(&self, name: &str) -> ApiResult<()> {
        let request = CreateCategoryRequest { name: name.into() };
        if let Some(made) = self.api.create_category(request).await?.category {
            let made = Category::from(made);
            self.list.change(|list| {
                if list.categories.iter().all(|category| category.id != made.id) {
                    list.categories.push(made);
                }
            });
        }
        Ok(())
    }

    pub async fn rename_category(&self, id: &str, name: &str) -> ApiResult<()> {
        let request = RenameCategoryRequest {
            category_id: id.into(),
            name: name.into(),
        };
        if let Some(renamed) = self.api.rename_category(request).await?.category {
            self.list.change(|list| {
                if let Some(category) = list.categories.iter_mut().find(|category| category.id == id) {
                    category.name = renamed.name;
                }
            });
        }
        Ok(())
    }

    /// Its channels stay, in no category.
    pub async fn delete_category(&self, id: &str) -> ApiResult<()> {
        let request = DeleteCategoryRequest { category_id: id.into() };
        self.api.delete_category(request).await?;
        self.list.change(|list| {
            list.categories.retain(|category| category.id != id);
            list.sort();
        });
        Ok(())
    }

    /// Moves a category up by one, or down.
    pub async fn move_category(&self, id: &str, up: bool) -> ApiResult<()> {
        let mut order: Vec<_> = self
            .list
            .get()
            .unwrap_or_default()
            .categories
            .into_iter()
            .map(|category| category.id)
            .collect();
        let from = order.iter().position(|category| category == id);
        let to = from.and_then(|from| if up { from.checked_sub(1) } else { Some(from + 1) });
        let (Some(from), Some(to)) = (from, to.filter(|to| *to < order.len())) else {
            return Ok(());
        };
        order.swap(from, to);
        let place = |(position, category_id)| CategoryPlacement {
            category_id,
            position: position as i32,
        };
        let request = ArrangeChannelsRequest {
            categories: order.into_iter().enumerate().map(place).collect(),
            ..Default::default()
        };
        let arranged = self.api.arrange_channels(request).await?;
        self.take_layout(arranged.layout.unwrap_or_default());
        Ok(())
    }

    fn take_layout(&self, layout: ChannelLayout) {
        self.list.change(|list| lay_out(list, layout));
    }

    fn put(&self, channel: Option<raindrop_proto::v1::Channel>) -> String {
        let channel = Channel::from(channel.unwrap_or_default());
        let id = channel.id.clone();
        self.list.change(|list| put(list, channel));
        id
    }
}

async fn read(api: &Api) -> ApiResult<ChannelList> {
    let listed = api.list_channels(ListChannelsRequest {}).await?;
    let mut list = ChannelList {
        channels: listed.channels.into_iter().map(Channel::from).collect(),
        categories: listed.categories.into_iter().map(Category::from).collect(),
    };
    list.sort();
    Ok(list)
}

fn apply(list: &mut ChannelList, event: &Event) -> Applied {
    match event {
        Event::ChannelCreated(channel) | Event::ChannelRenamed(channel) | Event::ChannelUpdated(channel) => {
            put(list, channel.clone().into());
        }
        Event::ChannelDeleted(deleted) => list.channels.retain(|channel| channel.id != deleted.channel_id),
        Event::ChannelLayout(layout) => lay_out(list, layout.clone()),
        event if changes_permissions(event) => return Applied::ReadAgain,
        _ => return Applied::Nothing,
    }
    Applied::Changed
}

fn put(list: &mut ChannelList, channel: Channel) {
    list.channels.retain(|known| known.id != channel.id);
    list.channels.push(channel);
    list.sort();
}

fn lay_out(list: &mut ChannelList, layout: ChannelLayout) {
    list.categories = layout.categories.into_iter().map(Category::from).collect();
    list.place(&layout.channels);
}

/// Whom the person has blocked, by id.
pub struct Blocked {
    api: Api,
    members: Arc<Followed<BTreeSet<String>>>,
}

impl Blocked {
    pub(crate) fn start(api: Api, updates: Updates, tasks: &Tasks) -> Self {
        let members = Arc::<Followed<BTreeSet<String>>>::default();
        let reading = api.clone();
        let read = move || -> futures_util::future::BoxFuture<'static, _> {
            let api = reading.clone();
            Box::pin(async move {
                let blocked = api.list_blocked(ListBlockedRequest {}).await?;
                Ok(blocked.user_ids.into_iter().collect())
            })
        };
        tasks.spawn(members.clone().follow(updates, read, |_, _| Applied::Nothing));
        Self { api, members }
    }

    pub fn members(&self) -> &Followed<BTreeSet<String>> {
        &self.members
    }

    /// Neither can write to the other while one has blocked them. They are not told.
    pub async fn set(&self, user_id: &str, is_blocked: bool) -> ApiResult<()> {
        let id = user_id.to_owned();
        if is_blocked {
            self.api
                .block_member(BlockMemberRequest { user_id: id.clone() })
                .await?;
        } else {
            self.api
                .unblock_member(UnblockMemberRequest { user_id: id.clone() })
                .await?;
        }
        self.members.change(|members| {
            if is_blocked {
                members.insert(id);
            } else {
                members.remove(&id);
            }
        });
        Ok(())
    }
}
