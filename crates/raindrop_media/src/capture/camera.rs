//! Cameras, with WebRTC's own means: V4L2 on Linux, DirectShow on Windows.

use std::{
    ffi::{CStr, CString, c_char, c_void},
    ptr::NonNull,
    slice,
    sync::{
        Arc,
        atomic::{AtomicU64, Ordering::Relaxed},
    },
    time::Duration,
};

use raindrop_media_api::{CameraDevice, Pixels, Size};

use super::Stop;

/// How often a camera that says nothing is looked for. None tells when it is unplugged.
const LOOKED_FOR_EVERY: Duration = Duration::from_secs(2);

/// How long a camera may take over its first picture.
const TO_BEGIN: Duration = Duration::from_secs(10);

/// As `camera.cc` has it.
#[repr(C)]
struct Picture {
    y: *const u8,
    u: *const u8,
    v: *const u8,
    stride_y: i32,
    stride_u: i32,
    stride_v: i32,
    width: i32,
    height: i32,
}

type Tell = unsafe extern "C" fn(*mut c_void, *const c_char, *const c_char);
type Take = unsafe extern "C" fn(*mut c_void, *const Picture);

unsafe extern "C" {
    fn raindrop_list_cameras(tell: Tell, context: *mut c_void);
    fn raindrop_open_camera(
        id: *const c_char,
        width: i32,
        height: i32,
        rate: i32,
        take: Take,
        context: *mut c_void,
    ) -> *mut c_void;
    fn raindrop_close_camera(camera: *mut c_void);
}

pub fn list() -> Vec<CameraDevice> {
    unsafe extern "C" fn tell(context: *mut c_void, id: *const c_char, name: *const c_char) {
        // SAFETY: the context is the list below, and both texts end with a zero and outlive this call.
        let (cameras, id, name) = unsafe {
            (
                &mut *context.cast::<Vec<CameraDevice>>(),
                CStr::from_ptr(id),
                CStr::from_ptr(name),
            )
        };
        cameras.push(CameraDevice {
            id: id.to_string_lossy().into_owned(),
            name: name.to_string_lossy().into_owned(),
            // A computer's camera looks at whoever uses it.
            is_front: true,
        });
    }
    let mut cameras = Vec::<CameraDevice>::new();
    // SAFETY: it calls `tell` only before it returns.
    unsafe { raindrop_list_cameras(tell, (&raw mut cameras).cast()) };
    cameras
}

type TakePicture = dyn Fn(Size, Pixels, &[u8]) + Send + Sync;

struct Taking {
    take: Box<TakePicture>,
    pictures: AtomicU64,
}

/// A camera that is on, and off once this is dropped.
struct Camera {
    handle: NonNull<c_void>,
    taking: Arc<Taking>,
}

impl Camera {
    fn open(id: &str, size: Size, frame_rate: u32, taking: Arc<Taking>) -> Option<Self> {
        let id = CString::new(id).ok()?;
        let whole = |number: u32| i32::try_from(number).unwrap_or(i32::MAX);
        // SAFETY: what `taken` reads is kept by this until the camera is closed, after which it is not called.
        let handle = unsafe {
            raindrop_open_camera(
                id.as_ptr(),
                whole(size.width),
                whole(size.height),
                whole(frame_rate),
                taken,
                Arc::as_ptr(&taking).cast_mut().cast(),
            )
        };
        let handle = NonNull::new(handle)?;
        Some(Self { handle, taking })
    }
}

impl Drop for Camera {
    fn drop(&mut self) {
        // SAFETY: it was opened, on this thread as it cannot be sent to another, and is closed once.
        unsafe { raindrop_close_camera(self.handle.as_ptr()) };
    }
}

unsafe extern "C" fn taken(context: *mut c_void, picture: *const Picture) {
    // SAFETY: both are valid during this call, as `Camera` and `camera.cc` promise.
    let (taking, picture) = unsafe { (&*context.cast::<Taking>(), &*picture) };
    let (Ok(width), Ok(height)) = (u32::try_from(picture.width), u32::try_from(picture.height)) else {
        return;
    };
    let size = Size { width, height };
    let mut bytes = Vec::with_capacity(Pixels::I420.length(size));
    let half = (width.div_ceil(2) as usize, height.div_ceil(2) as usize);
    let planes = [
        (picture.y, picture.stride_y, (width as usize, height as usize)),
        (picture.u, picture.stride_u, half),
        (picture.v, picture.stride_v, half),
    ];
    for (start, stride, (width, height)) in planes {
        let stride = usize::try_from(stride).unwrap_or_default();
        if start.is_null() || stride < width {
            return;
        }
        for row in 0..height {
            // SAFETY: a plane has `height` rows of `width` bytes that are `stride` apart.
            bytes.extend_from_slice(unsafe { slice::from_raw_parts(start.add(row * stride), width) });
        }
    }
    taking.pictures.fetch_add(1, Relaxed);
    (taking.take)(size, Pixels::I420, &bytes);
}

/// Films until it is stopped. `opened` is told whether it began, and this returns whether it ended by itself after that.
pub fn film(
    device: Option<&str>,
    size: Size,
    frame_rate: u32,
    stop: &Stop,
    take: impl Fn(Size, Pixels, &[u8]) + Send + Sync + 'static,
    opened: impl FnOnce(Result<(), String>),
) -> bool {
    let cameras = list();
    let chosen = match device {
        Some(device) => cameras.iter().find(|camera| camera.id == device),
        None => cameras.first(),
    };
    let Some(chosen) = chosen else {
        opened(Err(if cameras.is_empty() {
            "no camera was found".into()
        } else {
            "that camera is not connected".into()
        }));
        return false;
    };
    let taking = Arc::new(Taking {
        take: Box::new(take),
        pictures: AtomicU64::new(0),
    });
    let Some(camera) = Camera::open(&chosen.id, size, frame_rate, taking) else {
        opened(Err("another program may be using it".into()));
        return false;
    };
    let count = || camera.taking.pictures.load(Relaxed);
    let mut waited = Duration::ZERO;
    let step = Duration::from_millis(20);
    while count() == 0 {
        if stop.wait(step) {
            return false;
        }
        waited += step;
        if waited >= TO_BEGIN {
            opened(Err("it gives no pictures".into()));
            return false;
        }
    }
    opened(Ok(()));
    let mut before = count();
    while !stop.wait(LOOKED_FOR_EVERY) {
        let now = count();
        if now == before && !list().iter().any(|camera| camera.id == chosen.id) {
            return true;
        }
        before = now;
    }
    false
}
