#include "flutter_window.h"

#include <audiopolicy.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <mmdeviceapi.h>
#include <wrl/client.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"

using Microsoft::WRL::ComPtr;

namespace {

// While a microphone is used for a call, Windows turns all other sound down by 80 % (Control Panel >
// Sound > Communications). In voice chat that would be the movie, so the app's own sound opts out.
// Returns how many sound streams were changed.
int KeepMovieLoud() {
  ComPtr<IMMDeviceEnumerator> devices;
  ComPtr<IMMDevice> speaker;
  ComPtr<IAudioSessionManager2> manager;
  ComPtr<IAudioSessionEnumerator> sessions;
  int total = 0, changed = 0;
  if (FAILED(CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL, IID_PPV_ARGS(&devices))) ||
      FAILED(devices->GetDefaultAudioEndpoint(eRender, eConsole, &speaker)) ||
      FAILED(speaker->Activate(__uuidof(IAudioSessionManager2), CLSCTX_ALL, nullptr,
                               reinterpret_cast<void**>(manager.GetAddressOf()))) ||
      FAILED(manager->GetSessionEnumerator(&sessions)) || FAILED(sessions->GetCount(&total))) {
    return 0;
  }
  for (int i = 0; i < total; i++) {
    ComPtr<IAudioSessionControl> session;
    ComPtr<IAudioSessionControl2> control;
    DWORD process = 0;
    if (SUCCEEDED(sessions->GetSession(i, &session)) && SUCCEEDED(session.As(&control)) &&
        SUCCEEDED(control->GetProcessId(&process)) && process == GetCurrentProcessId() &&
        SUCCEEDED(control->SetDuckingPreference(TRUE))) {
      changed++;
    }
  }
  return changed;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  flutter::MethodChannel<flutter::EncodableValue> device(
      flutter_controller_->engine()->messenger(), "prism/device",
      &flutter::StandardMethodCodec::GetInstance());
  device.SetMethodCallHandler([](const auto& call, auto result) {
    if (call.method_name() == "keepMovieLoud") {
      result->Success(flutter::EncodableValue(KeepMovieLoud()));
    } else {
      result->NotImplemented();
    }
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
