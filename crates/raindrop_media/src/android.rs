//! WebRTC finds Android's sound devices through Java, so it needs the app's context once before the first call.

use jni::{
    JNIEnv,
    objects::{JClass, JObject},
    sys::jboolean,
};

/// `com.raindrop.media.MediaLibrary.initialize(context)`, in the app's Kotlin.
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_raindrop_media_MediaLibrary_initialize(
    env: JNIEnv<'_>,
    _class: JClass<'_>,
    context: JObject<'_>,
) -> jboolean {
    env.get_java_vm()
        .is_ok_and(|vm| livekit::webrtc::android::initialize_android_context(&vm, &context))
        .into()
}
