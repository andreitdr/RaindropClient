// Cameras on Windows and Linux. WebRTC has them, and LiveKit's Rust interface does not pass them on.

#include <cstdint>
#include <memory>
#include <utility>

#include "api/video/i420_buffer.h"
#include "api/video/video_frame.h"
#include "api/video/video_sink_interface.h"
#include "modules/video_capture/video_capture_factory.h"

namespace {

using Info = webrtc::VideoCaptureModule::DeviceInfo;

struct Picture {
  const uint8_t* y;
  const uint8_t* u;
  const uint8_t* v;
  int32_t stride_y;
  int32_t stride_u;
  int32_t stride_v;
  int32_t width;
  int32_t height;
};

using Tell = void (*)(void* context, const char* id, const char* name);
using Take = void (*)(void* context, const Picture* picture);

class Camera : public webrtc::VideoSinkInterface<webrtc::VideoFrame> {
 public:
  Camera(webrtc::scoped_refptr<webrtc::VideoCaptureModule> module, Take take, void* context)
      : module_(std::move(module)), take_(take), context_(context) {}

  ~Camera() override {
    module_->StopCapture();
    module_->DeRegisterCaptureDataCallback();
  }

  bool Start(const webrtc::VideoCaptureCapability& capability) {
    module_->RegisterCaptureDataCallback(this);
    return module_->StartCapture(capability) == 0;
  }

  void OnFrame(const webrtc::VideoFrame& frame) override {
    auto buffer = frame.video_frame_buffer()->ToI420();
    if (!buffer) {
      return;
    }
    const Picture picture = {buffer->DataY(),   buffer->DataU(),   buffer->DataV(), buffer->StrideY(),
                             buffer->StrideU(), buffer->StrideV(), buffer->width(), buffer->height()};
    take_(context_, &picture);
  }

 private:
  webrtc::scoped_refptr<webrtc::VideoCaptureModule> module_;
  Take take_;
  void* context_;
};

}  // namespace

// Calls `tell` with each camera there is, before it returns.
extern "C" void raindrop_list_cameras(Tell tell, void* context) {
  std::unique_ptr<Info> info(webrtc::VideoCaptureFactory::CreateDeviceInfo());
  if (!info) {
    return;
  }
  const uint32_t count = info->NumberOfDevices();
  for (uint32_t at = 0; at < count; ++at) {
    char name[webrtc::kVideoCaptureDeviceNameLength] = {};
    char id[webrtc::kVideoCaptureUniqueNameLength] = {};
    if (info->GetDeviceName(at, name, sizeof(name), id, sizeof(id)) == 0) {
      tell(context, id, name);
    }
  }
}

// `take` is called from the camera's own thread until `raindrop_close_camera` returns. Null when it does not open.
extern "C" void* raindrop_open_camera(const char* id, int32_t width, int32_t height, int32_t rate, Take take,
                                      void* context) {
  auto module = webrtc::VideoCaptureFactory::Create(id);
  if (!module) {
    return nullptr;
  }
  webrtc::VideoCaptureCapability wanted;
  wanted.width = width;
  wanted.height = height;
  wanted.maxFPS = rate;
  wanted.videoType = webrtc::VideoType::kI420;
  std::unique_ptr<Info> info(webrtc::VideoCaptureFactory::CreateDeviceInfo());
  webrtc::VideoCaptureCapability best;
  if (info && info->GetBestMatchedCapability(id, wanted, best) >= 0) {
    wanted = best;
  }
  auto camera = std::make_unique<Camera>(std::move(module), take, context);
  return camera->Start(wanted) ? camera.release() : nullptr;
}

// On the thread that opened it.
extern "C" void raindrop_close_camera(void* camera) {
  delete static_cast<Camera*>(camera);
}
