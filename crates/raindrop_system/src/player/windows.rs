//! The player of Windows, which is the system's own.

use std::sync::mpsc::Sender;

use windows::{
    Foundation::TypedEventHandler,
    Graphics::DirectX::Direct3D11::IDirect3DSurface,
    Media::{
        Core::MediaSource,
        Playback::{MediaPlaybackSession, MediaPlaybackState, MediaPlayer},
    },
    Storage::StorageFile,
    Win32::{
        Foundation::HMODULE,
        Graphics::{
            Direct3D::{D3D_DRIVER_TYPE_HARDWARE, D3D_DRIVER_TYPE_WARP},
            Direct3D11::{
                D3D11_BIND_RENDER_TARGET, D3D11_BIND_SHADER_RESOURCE, D3D11_CPU_ACCESS_READ,
                D3D11_CREATE_DEVICE_BGRA_SUPPORT, D3D11_MAP_READ, D3D11_MAPPED_SUBRESOURCE, D3D11_SDK_VERSION,
                D3D11_TEXTURE2D_DESC, D3D11_USAGE_DEFAULT, D3D11_USAGE_STAGING, D3D11CreateDevice, ID3D11Device,
                ID3D11DeviceContext, ID3D11Texture2D,
            },
            Dxgi::{
                Common::{DXGI_FORMAT_B8G8R8A8_UNORM, DXGI_SAMPLE_DESC},
                IDXGISurface,
            },
        },
        System::WinRT::Direct3D11::CreateDirect3D11SurfaceFromDXGISurface,
    },
    core::{Error, HSTRING, Interface, Result},
};

use super::{Frame, Job, Order, fitting, hold};

/// Plays until it is told to close.
pub fn play(job: Job) -> Result<()> {
    let player = Open(MediaPlayer::new()?);
    let player = &player.0;
    // What is said between two people is no business of the system's media controls.
    player.CommandManager()?.SetIsEnabled(false)?;
    player.SetAutoPlay(job.plays)?;
    player.SetIsMuted(!job.plays || cfg!(any(test, feature = "silent")))?;
    player.SetIsVideoFrameServerEnabled(job.edge.is_some())?;
    let session = player.PlaybackSession()?;
    follow(player, &session, &job.tell)?;
    let path = HSTRING::from(job.path.as_os_str());
    let file = StorageFile::GetFileFromPathAsync(&path)?.join()?;
    player.SetSource(&MediaSource::CreateFromStorageFile(&file)?)?;

    let mut edge = job.edge.unwrap_or_default();
    let mut canvas: Option<Canvas> = None;
    for order in job.orders {
        let mut draws = false;
        match order {
            // From its end it begins again.
            Order::Play => player.Play()?,
            Order::Pause => player.Pause()?,
            Order::Seek(to) => session.SetPosition(to.into())?,
            Order::Edge(other) => {
                edge = other;
                draws = canvas.is_some();
            }
            Order::Look => {}
            Order::Draw => draws = true,
            Order::Fail => return Err(Error::empty()),
            Order::Close => return Ok(()),
        }
        let position = session.Position()?.into();
        let length = session.NaturalDuration()?.into();
        let size = (session.NaturalVideoWidth()?, session.NaturalVideoHeight()?);
        let is_playing = session.PlaybackState()? == MediaPlaybackState::Playing;
        job.shared.update(|playing| {
            playing.is_playing = is_playing;
            playing.position = position;
            playing.length = length;
            playing.size = size;
        });
        let size = fitting(hold(&job.shared.playing).size, edge);
        if draws && size.0 > 0 && size.1 > 0 {
            let canvas = match &mut canvas {
                Some(canvas) if canvas.size == size => canvas,
                _ => canvas.insert(Canvas::new(size)?),
            };
            job.shared.show(canvas.draw(player)?);
        }
    }
    Ok(())
}

/// Lets go of the file when it ends, however it does.
struct Open(MediaPlayer);

impl Drop for Open {
    fn drop(&mut self) {
        // There is nobody left to tell if it fails.
        let _ = self.0.Close();
    }
}

/// Has the player tell what happens. It does so from threads of its own.
fn follow(player: &MediaPlayer, session: &MediaPlaybackSession, tell: &Sender<Order>) -> Result<()> {
    let sender = |order: fn() -> Order| {
        let tell = tell.clone();
        move || {
            // It fails when nobody plays it any more.
            let _ = tell.send(order());
            Ok(())
        }
    };
    let look = || {
        let send = sender(|| Order::Look);
        TypedEventHandler::new(move |_, _| send())
    };
    session.PlaybackStateChanged(&look())?;
    session.PositionChanged(&look())?;
    session.NaturalDurationChanged(&look())?;
    session.NaturalVideoSizeChanged(&look())?;
    session.SeekCompleted(&look())?;
    let end = sender(|| Order::Look);
    player.MediaEnded(&TypedEventHandler::new(move |_, _| end()))?;
    let draw = sender(|| Order::Draw);
    player.VideoFrameAvailable(&TypedEventHandler::new(move |_, _| draw()))?;
    let fail = sender(|| Order::Fail);
    player.MediaFailed(&TypedEventHandler::new(move |_, _| fail()))?;
    Ok(())
}

/// Where the player draws, and what it is read from.
struct Canvas {
    size: (u32, u32),
    context: ID3D11DeviceContext,
    drawn: ID3D11Texture2D,
    /// The same as the player knows it.
    surface: IDirect3DSurface,
    /// Only what is made to be read can be.
    read: ID3D11Texture2D,
}

impl Canvas {
    fn new(size: (u32, u32)) -> Result<Self> {
        let (device, context) = device()?;
        let texture = |usage, bind, access| {
            let about = D3D11_TEXTURE2D_DESC {
                Width: size.0,
                Height: size.1,
                MipLevels: 1,
                ArraySize: 1,
                Format: DXGI_FORMAT_B8G8R8A8_UNORM,
                SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
                Usage: usage,
                BindFlags: bind,
                CPUAccessFlags: access,
                MiscFlags: 0,
            };
            let mut texture = None;
            // SAFETY: the description and the place for the texture live through the call.
            unsafe { device.CreateTexture2D(&about, None, Some(&mut texture)) }?;
            texture.ok_or_else(Error::empty)
        };
        let bind = (D3D11_BIND_RENDER_TARGET.0 | D3D11_BIND_SHADER_RESOURCE.0).cast_unsigned();
        let drawn: ID3D11Texture2D = texture(D3D11_USAGE_DEFAULT, bind, 0)?;
        let read = texture(D3D11_USAGE_STAGING, 0, D3D11_CPU_ACCESS_READ.0.cast_unsigned())?;
        // SAFETY: it is a surface, of the one texture above.
        let surface = unsafe { CreateDirect3D11SurfaceFromDXGISurface(&drawn.cast::<IDXGISurface>()?) }?;
        Ok(Self {
            size,
            context,
            surface: surface.cast()?,
            drawn,
            read,
        })
    }

    fn draw(&self, player: &MediaPlayer) -> Result<Frame> {
        player.CopyFrameToVideoSurface(&self.surface)?;
        let (width, height) = self.size;
        let mut pixels = Vec::with_capacity(width as usize * height as usize * 4);
        let mut mapped = D3D11_MAPPED_SUBRESOURCE::default();
        // SAFETY: both textures have this size and format, and the rows are read only while they are mapped.
        unsafe {
            self.context.CopyResource(&self.read, &self.drawn);
            self.context.Map(&self.read, 0, D3D11_MAP_READ, 0, Some(&mut mapped))?;
            for row in 0..height as usize {
                let start = mapped.pData.cast::<u8>().add(row * mapped.RowPitch as usize);
                let row = std::slice::from_raw_parts(start, width as usize * 4);
                for [blue, green, red, _] in row.as_chunks().0 {
                    pixels.extend([red, green, blue, &u8::MAX]);
                }
            }
            self.context.Unmap(&self.read, 0);
        }
        Ok(Frame { width, height, pixels })
    }
}

/// The graphics card's, or one that Windows has the processor stand in for.
fn device() -> Result<(ID3D11Device, ID3D11DeviceContext)> {
    let make = |kind| {
        let (mut device, mut context) = (None, None);
        // SAFETY: the places for both live through the call.
        unsafe {
            D3D11CreateDevice(
                None,
                kind,
                HMODULE::default(),
                D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                None,
                D3D11_SDK_VERSION,
                Some(&mut device),
                None,
                Some(&mut context),
            )
        }?;
        device.zip(context).ok_or_else(Error::empty)
    };
    make(D3D_DRIVER_TYPE_HARDWARE).or_else(|_| make(D3D_DRIVER_TYPE_WARP))
}
